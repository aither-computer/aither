//! The CSV-to-training boundary, including the Iris data used by Bend.

use aither_data::{Error, Frame};
use arrow::datatypes::DataType;
use proptest::prelude::*;

#[test]
fn iris_features_and_labels_stay_aligned() {
    let frame = Frame::read_csv(include_bytes!("../../../examples/iris.csv")).unwrap();
    let batch = frame.batch();
    assert_eq!((batch.num_rows(), batch.num_columns()), (150, 5));
    assert_eq!(batch.schema().field(0).data_type(), &DataType::Float32);
    assert_eq!(batch.schema().field(4).data_type(), &DataType::Utf8);

    let features = frame.numeric_tensor().unwrap();
    assert_eq!(features.shape().unwrap(), &[150, 4]);
    let values = features.data().typed_data::<f32>();
    assert_eq!(&values[..4], &[5.1, 3.5, 1.4, 0.2]);
    assert_eq!(&values[200..204], &[7.0, 3.2, 4.7, 1.4]);
    assert_eq!(&values[400..404], &[6.3, 3.3, 6.0, 2.5]);
    assert_eq!(&values[596..], &[5.9, 3.0, 5.1, 1.8]);

    let labels = frame.codes("target").unwrap();
    assert_eq!(
        labels.names,
        ["Iris-setosa", "Iris-versicolor", "Iris-virginica"]
    );
    assert!(labels.ids.into_iter().eq((0..150).map(|row| row / 50)));
}

#[test]
fn quoted_fields_blank_lines_and_reordered_features() {
    let frame = Frame::read_csv(
        b"x,\"class,name\",y\r\n1,\"z,1\",2\r\n\r\n3,\"a\"\"b\nc\",4\r\n5,\"z,1\",6",
    )
    .unwrap();
    let labels = frame.codes("class,name").unwrap();
    assert_eq!(labels.names, ["z,1", "a\"b\nc"]);
    assert_eq!(labels.ids, [0, 1, 0]);
    let xy = frame.tensor(&["y", "x"]).unwrap();
    assert_eq!(xy.shape().unwrap(), &[3, 2]);
    assert_eq!(xy.data().typed_data::<f32>(), &[2., 1., 4., 3., 6., 5.]);
}

#[test]
fn late_text_keeps_original_spelling_and_empty_labels() {
    let frame = Frame::read_csv(b"x,label\n1,001\n2,1\n3,\n4,n/a\n5,001\n").unwrap();
    let labels = frame.codes("label").unwrap();
    assert_eq!(labels.names, ["001", "1", "", "n/a"]);
    assert_eq!(labels.ids, [0, 1, 2, 3, 0]);
    let x = frame.numeric_tensor().unwrap();
    assert_eq!(x.shape().unwrap(), &[5, 1]);
    assert_eq!(x.data().typed_data::<f32>(), &[1., 2., 3., 4., 5.]);
}

#[test]
fn an_empty_field_in_a_number_column_is_missing() {
    let frame = Frame::read_csv(b"x,y,label\n1,,a\n,5,b\n3,6,\n").unwrap();
    assert_eq!(
        frame.batch().schema().field(0).data_type(),
        &DataType::Float32
    );
    assert_eq!(frame.missing("x").unwrap(), 1);
    assert_eq!(frame.missing("y").unwrap(), 1);
    // An empty label is text, not a missing value.
    assert_eq!(frame.missing("label").unwrap(), 0);
    assert!(matches!(
        frame.numeric_tensor(),
        Err(Error::MissingValues { column, rows: 1 }) if column == "x"
    ));

    let full = frame.drop_missing(&["x", "y"]).unwrap();
    assert_eq!(
        full.numeric_tensor().unwrap().data().typed_data::<f32>(),
        &[3., 6.]
    );
    assert_eq!(full.codes("label").unwrap().names, [""]);
    assert_eq!(frame.drop_missing(&["y"]).unwrap().batch().num_rows(), 2);
    assert_eq!(frame.drop_missing(&[]).unwrap(), frame);

    let filled = frame.fill_missing("x", 0.5).unwrap();
    assert_eq!(
        filled.tensor(&["x"]).unwrap().data().typed_data::<f32>(),
        &[1., 0.5, 3.]
    );
    assert_eq!(filled.missing("y").unwrap(), 1);
    assert!(matches!(
        frame.fill_missing("label", 0.),
        Err(Error::NotNumeric(_))
    ));
    assert!(matches!(frame.missing("z"), Err(Error::Missing(_))));

    // Nothing says that a column without any value holds numbers.
    let empty = Frame::read_csv(b"x,y\n1,\n2,\n").unwrap();
    assert_eq!(empty.batch().schema().field(1).data_type(), &DataType::Utf8);
}

#[test]
fn rejects_missing_or_ambiguous_headers_and_invalid_rows() {
    assert!(matches!(Frame::read_csv(b""), Err(Error::NoHeader)));
    assert!(matches!(Frame::read_csv(b"x,x\n1,2"), Err(Error::Duplicate(n)) if n == "x"));
    for csv in [b"x,y\n1,2\n3".as_slice(), b"x,y\n1,2,3", b"x,y\n1,\xff"] {
        assert!(matches!(Frame::read_csv(csv), Err(Error::Csv(_))));
    }
}

#[test]
fn refuses_missing_and_wrong_kind_of_column() {
    let frame = Frame::read_csv(b"x,label\n1,z").unwrap();
    assert!(matches!(frame.tensor(&["x", "y"]), Err(Error::Missing(n)) if n == "y"));
    assert!(matches!(frame.codes("z"), Err(Error::Missing(n)) if n == "z"));
    assert!(matches!(frame.tensor(&["label"]), Err(Error::NotNumeric(n)) if n == "label"));
    assert!(matches!(frame.codes("x"), Err(Error::NotText(n)) if n == "x"));
}

#[test]
fn refuses_zero_sized_tensor_dimensions() {
    for csv in [b"x,y\n".as_slice(), b"label\nz\n"] {
        let frame = Frame::read_csv(csv).unwrap();
        assert!(matches!(frame.numeric_tensor(), Err(Error::EmptyTensor)));
        assert!(matches!(frame.tensor(&[]), Err(Error::EmptyTensor)));
    }
}

proptest! {
    #[test]
    fn missing_values_are_counted_dropped_and_filled(
        rows in prop::collection::vec((prop::option::of(-1000i16..1000), 0u8..9), 1..60),
        fill in -5i8..5,
    ) {
        prop_assume!(rows.iter().any(|row| row.0.is_some()));
        let mut csv = String::from("x,row\n");
        for (x, row) in &rows {
            let x = x.map(|x| x.to_string()).unwrap_or_default();
            csv += &format!("{x},{row}\n");
        }
        let frame = Frame::read_csv(csv.as_bytes()).unwrap();
        let present: Vec<[f32; 2]> = rows.iter().filter_map(|&(x, row)| Some([x?.into(), row.into()])).collect();
        prop_assert_eq!(frame.missing("x").unwrap(), rows.len() - present.len());
        prop_assert_eq!(frame.numeric_tensor().is_ok(), present.len() == rows.len());

        let dropped = frame.drop_missing(&["x"]).unwrap().numeric_tensor().unwrap();
        prop_assert_eq!(dropped.data().typed_data::<f32>(), present.concat());
        let filled = frame.fill_missing("x", fill.into()).unwrap().numeric_tensor().unwrap();
        let expected: Vec<f32> = rows.iter()
            .flat_map(|&(x, row)| [x.map_or(fill.into(), f32::from), row.into()])
            .collect();
        prop_assert_eq!(filled.data().typed_data::<f32>(), expected);
    }

    #[test]
    fn labels_round_trip_in_first_seen_order(labels in prop::collection::vec("[a-e]", 1..100)) {
        let input = format!("label\n{}", labels.join("\n"));
        let frame = Frame::read_csv(input.as_bytes()).unwrap();
        let codes = frame.codes("label").unwrap();
        let mut expected = Vec::new();
        prop_assert_eq!(codes.ids.len(), labels.len());
        for (label, id) in labels.iter().zip(codes.ids) {
            if !expected.contains(&label.as_str()) {
                expected.push(label.as_str());
            }
            prop_assert_eq!(codes.names[id as usize], label);
        }
        prop_assert_eq!(codes.names, expected);
    }
}
