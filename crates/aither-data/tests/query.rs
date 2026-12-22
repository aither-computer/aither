//! Frames into DataFusion and back, and the row order that training relies on.

use std::sync::Arc;

use aither_data::datafusion::common::JoinType;
use aither_data::datafusion::functions_aggregate::expr_fn::sum;
use aither_data::datafusion::prelude::{ident, lit};
use aither_data::{Error, Frame};
use arrow::array::{ArrayRef, Float32Array, Int64Array, StringViewArray};
use arrow::record_batch::RecordBatch;
use proptest::prelude::*;

fn run<T>(future: impl Future<Output = T>) -> T {
    let runtime = tokio::runtime::Builder::new_current_thread().build();
    runtime.unwrap().block_on(future)
}

fn values(frame: &Frame) -> Vec<f32> {
    let tensor = frame.numeric_tensor().unwrap();
    tensor.data().typed_data().to_vec()
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(32))]

    // More rows than one DataFusion batch, so order is not an accident of size.
    #[test]
    fn filters_keep_order_and_groups_repeat(
        seed in any::<u32>(), count in 1usize..20_000, least in 0u32..100,
    ) {
        let rows: Vec<_> = (0..count as u32)
            .map(|i| i.wrapping_mul(2_654_435_761).wrapping_add(seed) >> 8)
            .map(|x| (x % 100, x % 7))
            .collect();
        let mut csv = String::from("Value,key\n");
        for (value, key) in &rows {
            csv += &format!("{value},{key}\n");
        }
        let frame = Frame::read_csv(csv.as_bytes()).unwrap();

        let kept = frame.dataframe().unwrap()
            .filter(ident("Value").gt_eq(lit(least))).unwrap()
            .select([ident("key"), ident("Value")]).unwrap();
        let kept = run(Frame::collect(kept)).unwrap();
        let expected: Vec<_> = rows.iter().filter(|row| row.0 >= least)
            .flat_map(|&(value, key)| [key as f32, value as f32]).collect();
        if expected.is_empty() {
            prop_assert_eq!((kept.batch().num_rows(), kept.batch().num_columns()), (0, 2));
        } else {
            prop_assert_eq!(values(&kept), expected);
        }

        let totals = frame.dataframe().unwrap()
            .aggregate(vec![ident("key")], vec![sum(ident("Value")).alias("total")]).unwrap();
        let first = run(Frame::collect(totals.clone())).unwrap();
        prop_assert_eq!(&first, &run(Frame::collect(totals)).unwrap());
        for group in values(&first).chunks(2) {
            let total: u32 = rows.iter().filter(|row| row.1 as f32 == group[0]).map(|row| row.0).sum();
            prop_assert_eq!(group[1], total as f32);
        }
    }
}

#[test]
fn a_join_needs_one_name_per_column() {
    let left = Frame::read_csv(b"A.b (cm),Kind\n1,x\n2,y\n3,\n").unwrap();
    let right = Frame::read_csv(b"Kind,size\ny,20\nx,10\n").unwrap();
    let joined = left
        .dataframe()
        .unwrap()
        .join(
            right.dataframe().unwrap().alias("sizes").unwrap(),
            JoinType::Inner,
            &["\"Kind\""],
            &["\"Kind\""],
            None,
        )
        .unwrap();
    assert!(matches!(run(Frame::collect(joined.clone())), Err(Error::Duplicate(n)) if n == "Kind"));
    let named = joined
        .select([ident("A.b (cm)"), ident("size")])
        .unwrap()
        .sort(vec![ident("size").sort(true, false)])
        .unwrap();
    assert_eq!(
        values(&run(Frame::collect(named)).unwrap()),
        [1., 10., 2., 20.]
    );
}

#[test]
fn a_column_of_nulls_is_missing_in_every_row() {
    let frame = Frame::read_csv(b"x\n1\n2\n").unwrap();
    let none = lit(aither_data::datafusion::common::ScalarValue::Null).alias("none");
    let query = frame
        .dataframe()
        .unwrap()
        .select([ident("x"), none])
        .unwrap();
    let frame = run(Frame::collect(query)).unwrap();
    assert_eq!(frame.missing("none").unwrap(), 2);
    assert_eq!(frame.drop_missing(&["x"]).unwrap().batch().num_rows(), 2);
    assert_eq!(frame.drop_missing(&["none"]).unwrap().batch().num_rows(), 0);
}

#[test]
fn new_frames_normalise_text_and_round_numbers() {
    let text: ArrayRef = Arc::new(StringViewArray::from(vec!["b", "a", "b"]));
    let whole: ArrayRef = Arc::new(Int64Array::from(vec![1, 16_777_217, 3]));
    let batch = RecordBatch::try_from_iter([("t", text), ("n", whole)]).unwrap();
    let frame = Frame::new(batch).unwrap();
    assert_eq!(frame.codes("t").unwrap().ids, [0, 1, 0]);
    assert_eq!(values(&frame), [1., 16_777_216., 3.]);

    let one: ArrayRef = Arc::new(Float32Array::from(vec![1.]));
    let twice = RecordBatch::try_from_iter([("x", one.clone()), ("x", one)]).unwrap();
    assert!(matches!(Frame::new(twice), Err(Error::Duplicate(n)) if n == "x"));
}
