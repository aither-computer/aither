//! `aither sql`: a read-only query over the files named on the command line.

use std::io::{self, Write};
use std::path::{Path, PathBuf};

use aither_data::Files;
use aither_data::datafusion::arrow::csv::Writer as CsvWriter;
use aither_data::datafusion::arrow::json::LineDelimitedWriter;
use aither_data::datafusion::arrow::record_batch::RecordBatch;
use clap::{Args, ValueEnum};
use futures_util::StreamExt;

use crate::Error;

#[derive(Args)]
pub struct Sql {
    /// The query, for example "SELECT * FROM iris LIMIT 5".
    query: String,
    /// CSV or Parquet files. Each is a table with the name of the file, or
    /// give the name: NAME=PATH.
    #[arg(required = true)]
    files: Vec<PathBuf>,
    /// `csv` and `json` (one object per line) write rows as they arrive.
    #[arg(long, value_enum, default_value_t = Format::Table)]
    format: Format,
}

#[derive(Clone, Copy, ValueEnum)]
enum Format {
    Table,
    Csv,
    Json,
}

fn named(file: &Path) -> Result<(String, PathBuf), Error> {
    // A path that exists is never split at `=`.
    if !file.exists()
        && let Some((name, path)) = file.to_str().and_then(|file| file.split_once('='))
        && !name.is_empty()
    {
        return Ok((name.into(), path.into()));
    }
    let name = file.file_stem().and_then(|name| name.to_str());
    let name = name.ok_or("give the table a name: NAME=PATH")?;
    Ok((name.into(), file.into()))
}

pub async fn run(args: Sql) -> Result<(), Error> {
    let files = Files::new();
    for file in &args.files {
        let (name, path) = named(file)?;
        files.add(&name, &path).await?;
    }
    let plan = files.plan(&args.query).await?;
    let mut out = io::BufWriter::new(io::stdout().lock());
    match args.format {
        Format::Table => {
            let text = plan.to_string().await?;
            writeln!(out, "{text}")?;
            out.flush()?;
        }
        Format::Csv => {
            let mut writer = CsvWriter::new(out);
            // The header, also when no row follows.
            let schema = plan.schema().as_arrow().clone();
            writer.write(&RecordBatch::new_empty(schema.into()))?;
            let mut batches = plan.execute_stream().await?;
            while let Some(batch) = batches.next().await {
                writer.write(&batch?)?;
            }
            writer.into_inner().flush()?;
        }
        Format::Json => {
            let mut writer = LineDelimitedWriter::new(out);
            let mut batches = plan.execute_stream().await?;
            while let Some(batch) = batches.next().await {
                writer.write(&batch?)?;
            }
            writer.finish()?;
            writer.into_inner().flush()?;
        }
    }
    Ok(())
}
