//! Tables for training and queries. A [`Frame`] is one Arrow record batch with
//! unique column names. [`Frame::read_csv`] makes `Float32` and `Utf8` columns;
//! an empty field in a number column is a missing value. Class numbers follow
//! first occurrence.
//!
//! The `sql` feature adds DataFusion, a large dependency. To select, filter,
//! join, group or sort, use its own `DataFrame`: `Frame::dataframe` starts one
//! and `Frame::collect` runs it. `Files` runs SQL over local CSV and Parquet
//! files. `aither_data::datafusion` is the version this crate uses.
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

#[cfg(feature = "sql")]
mod sql;

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use arrow::array::{Array, ArrayRef, BooleanArray, Float32Array, StringArray, StringBuilder};
use arrow::buffer::Buffer;
use arrow::compute::{cast, filter_record_batch};
use arrow::datatypes::{DataType, Field, Schema};
use arrow::error::ArrowError;
use arrow::record_batch::RecordBatch;
use arrow::tensor::Float32Tensor;
use csv::{Reader, StringRecord};

#[cfg(feature = "sql")]
pub use datafusion;
#[cfg(feature = "sql")]
pub use sql::Files;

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
    /// The column has missing values. Drop or fill them first.
    #[error("column {column:?} has {rows} missing values; drop or fill them first")]
    MissingValues {
        /// The first selected column with a missing value.
        column: String,
        /// Number of rows without a value.
        rows: usize,
    },
    /// The query engine rejected a query or failed to run it.
    #[cfg(feature = "sql")]
    #[error(transparent)]
    Query(#[from] datafusion::error::DataFusionError),
    /// A table needs a readable `.csv` or `.parquet` file.
    #[cfg(feature = "sql")]
    #[error("cannot read {0:?} as a CSV or Parquet file")]
    File(std::path::PathBuf),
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

/// A table whose column names are unique. Copies share the column buffers.
#[derive(Debug, Clone, PartialEq)]
pub struct Frame(RecordBatch);

impl Frame {
    /// Wrap an Arrow batch. Column names must be unique. The large and view
    /// text types become `Utf8`; other types are kept.
    pub fn new(batch: RecordBatch) -> Result<Self, Error> {
        let schema = batch.schema();
        check_names(schema.fields().iter().map(|field| field.name().as_str()))?;
        if !schema.fields().iter().any(|field| is_other_text(field)) {
            return Ok(Self(batch));
        }
        let mut fields = Vec::with_capacity(schema.fields().len());
        let mut columns = Vec::with_capacity(schema.fields().len());
        for (field, column) in schema.fields().iter().zip(batch.columns()) {
            if is_other_text(field) {
                fields.push(field.as_ref().clone().with_data_type(DataType::Utf8));
                columns.push(cast(column, &DataType::Utf8)?);
            } else {
                fields.push(field.as_ref().clone());
                columns.push(Arc::clone(column));
            }
        }
        let schema = Schema::new_with_metadata(fields, schema.metadata().clone());
        Ok(Self(RecordBatch::try_new(Arc::new(schema), columns)?))
    }

    /// Read a UTF-8 CSV with a header from a bounded byte slice (at most
    /// `i32::MAX` bytes). Blank lines are skipped. Rows must match the header.
    /// A column is numeric if every nonempty field parses as an `f32` and at
    /// least one does; its empty fields are missing values. Any other column
    /// keeps its original fields, including empty strings, as text.
    pub fn read_csv(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() > i32::MAX as usize {
            return Err(Error::InputTooLarge);
        }
        let mut reader = Reader::from_reader(bytes);
        let headers = reader.headers()?;
        if headers.is_empty() {
            return Err(Error::NoHeader);
        }
        check_names(headers)?;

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

    /// Number of rows without a value in this column.
    pub fn missing(&self, name: &str) -> Result<usize, Error> {
        Ok(self.column(name)?.logical_null_count())
    }

    /// Keep the rows that have a value in all the named columns, in order.
    pub fn drop_missing(&self, names: &[&str]) -> Result<Self, Error> {
        let columns = names
            .iter()
            .map(|name| self.column(name))
            .collect::<Result<Vec<_>, _>>()?;
        if columns
            .iter()
            .all(|column| column.logical_null_count() == 0)
        {
            return Ok(self.clone());
        }
        // Some types, such as `Null`, have missing values but no null buffer.
        let present: Vec<_> = columns.iter().filter_map(|c| c.logical_nulls()).collect();
        let keep: BooleanArray = (0..self.0.num_rows())
            .map(|row| Some(present.iter().all(|column| column.is_valid(row))))
            .collect();
        Ok(Self(filter_record_batch(&self.0, &keep)?))
    }

    /// Replace the missing values of a numeric column. The column becomes
    /// `Float32`, the type of a feature tensor.
    pub fn fill_missing(&self, name: &str, value: f32) -> Result<Self, Error> {
        let numbers = numbers(name, self.column(name)?)?;
        let filled: Float32Array = numbers
            .iter()
            .map(|number| Some(number.unwrap_or(value)))
            .collect();
        let schema = self.0.schema();
        let index = schema.index_of(name)?;
        let mut fields = schema.fields().to_vec();
        fields[index] = Arc::new(Field::new(name, DataType::Float32, false));
        let mut columns = self.0.columns().to_vec();
        columns[index] = Arc::new(filled);
        let schema = Schema::new_with_metadata(fields, schema.metadata().clone());
        Ok(Self(RecordBatch::try_new(Arc::new(schema), columns)?))
    }

    /// Make a row-major `[rows, features]` tensor in the requested column
    /// order. Every numeric type is rounded to `f32`. A missing value is an error.
    pub fn tensor(&self, features: &[&str]) -> Result<Float32Tensor<'static>, Error> {
        let columns = features
            .iter()
            .map(|&name| features_of(name, self.column(name)?))
            .collect::<Result<Vec<_>, _>>()?;
        self.pack(&columns)
    }

    /// Make a row-major tensor from all numeric columns in file order.
    pub fn numeric_tensor(&self) -> Result<Float32Tensor<'static>, Error> {
        let schema = self.0.schema();
        let columns = schema
            .fields()
            .iter()
            .zip(self.0.columns())
            .filter(|(field, _)| field.data_type().is_numeric())
            .map(|(field, column)| features_of(field.name(), column))
            .collect::<Result<Vec<_>, _>>()?;
        self.pack(&columns)
    }

    fn pack(&self, columns: &[Float32Array]) -> Result<Float32Tensor<'static>, Error> {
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
        check_present(name, labels)?;
        let mut lookup = HashMap::new();
        let mut names = Vec::new();
        let mut ids = Vec::with_capacity(self.0.num_rows());
        for row in 0..self.0.num_rows() {
            let label = labels.value(row);
            let id = lookup.entry(label).or_insert_with(|| {
                // Utf8 offsets are `i32`, so there are at most `i32::MAX + 1`
                // rows with distinct labels.
                let id = names.len() as u32;
                names.push(label);
                id
            });
            ids.push(*id);
        }
        Ok(Codes { names, ids })
    }
}

fn check_names<'a>(names: impl IntoIterator<Item = &'a str>) -> Result<(), Error> {
    let mut seen = HashSet::new();
    for name in names {
        if !seen.insert(name) {
            return Err(Error::Duplicate(name.into()));
        }
    }
    Ok(())
}

fn is_other_text(field: &Field) -> bool {
    matches!(field.data_type(), DataType::LargeUtf8 | DataType::Utf8View)
}

fn check_present(name: &str, column: &dyn Array) -> Result<(), Error> {
    match column.null_count() {
        0 => Ok(()),
        rows => Err(Error::MissingValues {
            column: name.into(),
            rows,
        }),
    }
}

fn numbers(name: &str, column: &ArrayRef) -> Result<Float32Array, Error> {
    if !column.data_type().is_numeric() {
        return Err(Error::NotNumeric(name.into()));
    }
    let numbers = cast(column, &DataType::Float32)?;
    // The cast result has the type asked for.
    let numbers = numbers.as_any().downcast_ref::<Float32Array>();
    Ok(numbers
        .ok_or_else(|| Error::NotNumeric(name.into()))?
        .clone())
}

fn features_of(name: &str, column: &ArrayRef) -> Result<Float32Array, Error> {
    let numbers = numbers(name, column)?;
    check_present(name, &numbers)?;
    Ok(numbers)
}

fn infer(text: StringArray) -> ArrayRef {
    let mut numbers = Vec::new();
    let mut found = false;
    for row in 0..text.len() {
        let field = text.value(row);
        if field.is_empty() {
            numbers.push(None);
            continue;
        }
        let Ok(value) = field.parse::<f32>() else {
            return Arc::new(text);
        };
        if !found {
            numbers.reserve_exact(text.len() - row);
            found = true;
        }
        numbers.push(Some(value));
    }
    if found || text.is_empty() {
        Arc::new(Float32Array::from(numbers))
    } else {
        Arc::new(text)
    }
}
