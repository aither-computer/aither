use std::path::Path;
use std::sync::Arc;

use arrow::compute::concat_batches;
use arrow::record_batch::RecordBatch;
use datafusion::common::TableReference;
use datafusion::execution::context::SQLOptions;
use datafusion::prelude::{
    CsvReadOptions, DataFrame, ParquetReadOptions, SessionConfig, SessionContext,
};

use crate::{Error, Frame};

impl Frame {
    /// Start a DataFusion query that reads this frame without copying it.
    ///
    /// It runs on one partition, so the same query on the same frame returns
    /// the same rows in the same order, and `select` and `filter` keep the input
    /// order. Training depends on that order. After a join or a group, sort if
    /// the order matters. Name columns with `ident`: `col`
    /// changes capitals to lower case and splits names at dots.
    ///
    /// ```
    /// use aither_data::Frame;
    /// use aither_data::datafusion::functions_aggregate::expr_fn::avg;
    /// use aither_data::datafusion::prelude::{ident, lit};
    ///
    /// # tokio::runtime::Runtime::new().unwrap().block_on(async {
    /// let frame = Frame::read_csv(b"kind,size\na,1\nb,9\na,3\n")?;
    /// let means = frame
    ///     .dataframe()?
    ///     .filter(ident("size").lt(lit(5)))?
    ///     .aggregate(vec![ident("kind")], vec![avg(ident("size")).alias("mean")])?;
    /// let means = Frame::collect(means).await?;
    /// assert_eq!(means.tensor(&["mean"])?.data().typed_data::<f32>(), &[2.]);
    /// # Ok::<(), aither_data::Error>(())
    /// # }).unwrap();
    /// ```
    pub fn dataframe(&self) -> Result<DataFrame, Error> {
        let config = SessionConfig::new().with_target_partitions(1);
        let context = SessionContext::new_with_config(config);
        Ok(context.read_batch(self.0.clone())?)
    }

    /// Run a query and keep its whole result in memory. Every result column
    /// needs its own name, so select or rename columns after a join.
    pub async fn collect(query: DataFrame) -> Result<Self, Error> {
        let schema = Arc::new(query.schema().as_arrow().clone());
        let batches = query.collect().await?;
        // A batch can be stricter about missing values than the plan.
        let schema = batches.first().map_or(schema, RecordBatch::schema);
        Self::new(concat_batches(&schema, &batches)?)
    }
}

/// SQL over local CSV and Parquet files, run by DataFusion on all cores.
///
/// A query sees only the files that were added, by name. It cannot create
/// tables, write files or change settings. As in any SQL engine, the row order
/// is unspecified without `ORDER BY`, and a floating-point `sum` can differ in
/// its last bits between runs because the addition order differs.
///
/// Types differ from [`Frame::read_csv`]: whole numbers are `Int64` and other
/// numbers `Float64`. The whole CSV file is read once to find them, so a late
/// value cannot make a query fail halfway.
pub struct Files(SessionContext);

impl Default for Files {
    fn default() -> Self {
        Self::new()
    }
}

impl Files {
    /// No tables yet.
    pub fn new() -> Self {
        let config = SessionConfig::new().with_information_schema(true);
        Self(SessionContext::new_with_config(config))
    }

    /// Add a `.csv` (with a header) or `.parquet` file as a table. A name
    /// that is not lower case needs double quotes in SQL.
    pub async fn add(&self, name: &str, path: &Path) -> Result<(), Error> {
        let table = TableReference::bare(name);
        if self.0.table_exist(table.clone())? {
            return Err(Error::Duplicate(name.into()));
        }
        let unreadable = || Error::File(path.into());
        let full = path.canonicalize().map_err(|_| unreadable())?;
        if !full.is_file() {
            return Err(unreadable());
        }
        let extension = full.extension().and_then(|e| e.to_str());
        let extension = extension.ok_or_else(unreadable)?;
        // A URL, unlike a path, is never treated as a glob pattern.
        let url = url::Url::from_file_path(&full).map_err(|()| unreadable())?;
        if extension.eq_ignore_ascii_case("csv") {
            let options = CsvReadOptions::new()
                .file_extension(extension)
                .newlines_in_values(true)
                .schema_infer_max_records(usize::MAX);
            self.0.register_csv(table, url.as_str(), options).await?;
        } else if extension.eq_ignore_ascii_case("parquet") {
            let options = ParquetReadOptions::new().file_extension(extension);
            self.0
                .register_parquet(table, url.as_str(), options)
                .await?;
        } else {
            return Err(unreadable());
        }
        Ok(())
    }

    /// Plan a read-only query. Use the result to stream or write the rows.
    pub async fn plan(&self, sql: &str) -> Result<DataFrame, Error> {
        let read_only = SQLOptions::new()
            .with_allow_ddl(false)
            .with_allow_dml(false)
            .with_allow_copy(false)
            .with_allow_statements(false);
        Ok(self.0.sql_with_options(sql, read_only).await?)
    }

    /// Run a read-only query and keep the whole result in memory.
    pub async fn sql(&self, sql: &str) -> Result<Frame, Error> {
        Frame::collect(self.plan(sql).await?).await
    }
}
