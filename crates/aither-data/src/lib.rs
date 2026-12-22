//! CSV data for training. A frame is one Arrow record batch with non-null
//! `Float32` and `Utf8` columns. Class numbers follow first occurrence.
//!
//! ```
//! use aither_data::Frame;
//!
//! let frame = Frame::read_csv(b"name,x,y\na,1,2\nb,3,4\na,5,6\n")?;
//! let features = frame.tensor(&["y", "x"])?;
//! assert_eq!(features.data().typed_data::<f32>(), &[2., 1., 4., 3., 6., 5.]);
//! assert_eq!(frame.codes("name")?.ids, [0, 1, 0]);
//! # Ok::<(), aither_data::Error>(())
//! ```

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use arrow::array::{Array, ArrayRef, Float32Array, StringArray, StringBuilder};
use arrow::buffer::Buffer;
use arrow::error::ArrowError;
use arrow::record_batch::RecordBatch;
use arrow::tensor::Float32Tensor;
use csv::{Reader, StringRecord};

/// A malformed input or an invalid choice of features or labels.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// The CSV exceeds the offset range of an Arrow Utf8 column.
    #[error("CSV input exceeds the 2 GiB - 1 byte limit")]
    InputTooLarge,
    /// No header record was present.
    #[error("missing CSV header")]
    NoHeader,
    /// A name would refer to more than one column.
    #[error("duplicate column {0:?}")]
    Duplicate(String),
    /// The reader rejected the encoding or record width.
    #[error(transparent)]
    Csv(#[from] csv::Error),
    /// An Arrow array or tensor could not be built.
    #[error(transparent)]
    Arrow(#[from] ArrowError),
    /// No column has this name.
    #[error("missing column {0:?}")]
    Missing(String),
    /// A feature column contains text.
    #[error("expected a numeric feature column, got text in {0:?}")]
    NotNumeric(String),
    /// The class column is numeric.
    #[error("expected a text label column, got numbers in {0:?}")]
    NotText(String),
    /// Arrow tensors need nonzero dimensions.
    #[error("a feature tensor needs at least one row and one numeric column")]
    EmptyTensor,
    /// The selected columns exceed the available address space or memory.
    #[error("feature tensor is too large")]
    TensorTooLarge,
}

/// Class names borrowed from a frame and one zero-based class number per row.
#[derive(Debug, PartialEq, Eq)]
pub struct Codes<'a> {
    /// Unique labels in order of first appearance.
    pub names: Vec<&'a str>,
    /// `names[ids[i] as usize]` is the original label of row `i`.
    pub ids: Vec<u32>,
}

/// A table whose column names are unique.
#[derive(Debug)]
pub struct Frame(RecordBatch);

impl Frame {
    /// Read a UTF-8 CSV with a header from a bounded byte slice (at most
    /// `i32::MAX` bytes). Blank lines are skipped. Rows must match the header.
    /// A column is numeric only if every field parses as an `f32`; otherwise
    /// all original fields, including empty strings, are kept as text.
    pub fn read_csv(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() > i32::MAX as usize {
            return Err(Error::InputTooLarge);
        }
        let mut reader = Reader::from_reader(bytes);
        let headers = reader.headers()?;
        check_headers(headers)?;

        // Keep the original spelling until the last row has been seen: a
        // trailing text value can turn a column starting with "001" into labels.
        let mut columns: Vec<_> = headers
            .iter()
            .map(|_| StringBuilder::with_capacity(0, 0))
            .collect();
        let mut row = StringRecord::new();
        while reader.read_record(&mut row)? {
            for (column, field) in columns.iter_mut().zip(&row) {
                column.append_value(field);
            }
        }
        let arrays = columns.into_iter().map(|mut column| infer(column.finish()));
        let fields = reader.headers()?.iter().zip(arrays);
        Ok(Self(RecordBatch::try_from_iter(fields)?))
    }

    /// Borrow the underlying Arrow columns and schema without copying data.
    pub fn batch(&self) -> &RecordBatch {
        &self.0
    }

    fn column(&self, name: &str) -> Result<&ArrayRef, Error> {
        self.0
            .column_by_name(name)
            .ok_or_else(|| Error::Missing(name.into()))
    }

    /// Make a row-major `[rows, features]` tensor in the requested column order.
    pub fn tensor(&self, features: &[&str]) -> Result<Float32Tensor<'static>, Error> {
        let columns = features
            .iter()
            .map(|&name| {
                self.column(name)?
                    .as_any()
                    .downcast_ref::<Float32Array>()
                    .ok_or_else(|| Error::NotNumeric(name.into()))
            })
            .collect::<Result<Vec<_>, _>>()?;
        self.pack(&columns)
    }

    /// Make a row-major tensor from all numeric columns in file order.
    pub fn numeric_tensor(&self) -> Result<Float32Tensor<'static>, Error> {
        let columns: Vec<_> = self
            .0
            .columns()
            .iter()
            .filter_map(|column| column.as_any().downcast_ref::<Float32Array>())
            .collect();
        self.pack(&columns)
    }

    fn pack(&self, columns: &[&Float32Array]) -> Result<Float32Tensor<'static>, Error> {
        let rows = self.0.num_rows();
        if rows == 0 || columns.is_empty() {
            return Err(Error::EmptyTensor);
        }
        let buffer = if let [column] = columns {
            column.values().inner().clone()
        } else {
            let len = rows
                .checked_mul(columns.len())
                .ok_or(Error::TensorTooLarge)?;
            let mut values = Vec::new();
            values
                .try_reserve_exact(len)
                .map_err(|_| Error::TensorTooLarge)?;
            for row in 0..rows {
                values.extend(columns.iter().map(|column| column.value(row)));
            }
            Buffer::from_vec(values)
        };
        let shape = vec![rows, columns.len()];
        Ok(Float32Tensor::try_new(buffer, Some(shape), None, None)?)
    }

    /// Encode a text column without sorting or copying its labels.
    pub fn codes(&self, name: &str) -> Result<Codes<'_>, Error> {
        let labels = self
            .column(name)?
            .as_any()
            .downcast_ref::<StringArray>()
            .ok_or_else(|| Error::NotText(name.into()))?;
        let mut lookup = HashMap::new();
        let mut names = Vec::new();
        let mut ids = Vec::with_capacity(self.0.num_rows());
        for row in 0..self.0.num_rows() {
            let label = labels.value(row);
            let id = lookup.entry(label).or_insert_with(|| {
                // There cannot be more labels than bytes in the bounded input.
                let id = names.len() as u32;
                names.push(label);
                id
            });
            ids.push(*id);
        }
        Ok(Codes { names, ids })
    }
}

fn check_headers(headers: &StringRecord) -> Result<(), Error> {
    if headers.is_empty() {
        return Err(Error::NoHeader);
    }
    let mut seen = HashSet::with_capacity(headers.len());
    for name in headers {
        if !seen.insert(name) {
            return Err(Error::Duplicate(name.into()));
        }
    }
    Ok(())
}

fn infer(text: StringArray) -> ArrayRef {
    let mut numbers = Vec::new();
    for row in 0..text.len() {
        let Ok(value) = text.value(row).parse::<f32>() else {
            return Arc::new(text);
        };
        if row == 0 {
            numbers.reserve_exact(text.len());
        }
        numbers.push(value);
    }
    Arc::new(Float32Array::from(numbers))
}
