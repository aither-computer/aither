//! Reading CSV into an Arrow frame, and turning its columns into features and
//! class numbers. Run with CodSpeed as `AGENTS.md` describes.

use aither_data::Frame;
use divan::{Bencher, black_box};

const IRIS: &[u8] = include_bytes!("../../../examples/iris.csv");

/// A CSV of `rows` rows with eight number columns and a text class column.
fn synthetic(rows: u32) -> Vec<u8> {
    let mut csv = String::from("a,b,c,d,e,f,g,h,target\n");
    for row in 0..rows {
        for column in 0..8 {
            let value = (row * 8 + column).wrapping_mul(2_654_435_761) >> 20;
            csv += &format!("{:.3},", value as f32 / 4096.0);
        }
        csv += ["setosa\n", "versicolor\n", "virginica\n"][row as usize % 3];
    }
    csv.into_bytes()
}

#[divan::bench]
fn read_csv_iris() -> Frame {
    Frame::read_csv(black_box(IRIS)).unwrap()
}

#[divan::bench(args = [1_000, 10_000])]
fn read_csv(bencher: Bencher, rows: u32) {
    let csv = synthetic(rows);
    bencher.bench(|| Frame::read_csv(black_box(&csv)).unwrap());
}

#[divan::bench(args = [1_000, 10_000])]
fn numeric_tensor(bencher: Bencher, rows: u32) {
    let frame = Frame::read_csv(&synthetic(rows)).unwrap();
    bencher.bench(|| black_box(&frame).numeric_tensor().unwrap());
}

#[divan::bench(args = [1_000, 10_000])]
fn codes(bencher: Bencher, rows: u32) {
    let frame = Frame::read_csv(&synthetic(rows)).unwrap();
    bencher.bench(|| black_box(&frame).codes("target").unwrap().ids);
}

fn main() {
    divan::main();
}
