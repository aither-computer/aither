//! Local training, prediction and web services in one executable.

mod sql;

use std::fs::File;
use std::io::{self, Read, Write};
use std::net::Ipv4Addr;
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::mpsc;
use std::time::Duration;

use aither_track::{Outcome, Recipe, Registry, Run, Stage};
use clap::{Args, CommandFactory, Parser, Subcommand};
use tokio::net::TcpListener;

type Error = Box<dyn std::error::Error + Send + Sync>;

const CSV_LIMIT: usize = 64 << 20;

#[derive(Parser)]
#[command(version, about)]
struct Cli {
    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Subcommand)]
enum Command {
    /// Train a softmax classifier and record the model and metrics.
    Run(Train),
    /// Repeat a recorded run and compare the results. Fails if they differ.
    Verify {
        /// The CSV that the run was trained on.
        csv: PathBuf,
        #[command(flatten)]
        source: Source,
    },
    /// Serve a recorded model over HTTP on localhost.
    Serve {
        #[command(flatten)]
        source: Source,
        #[arg(long, default_value_t = 8200)]
        port: u16,
    },
    /// Read headerless feature rows from stdin and print JSON predictions.
    Predict(Source),
    /// Name runs as versions of a model and move them between stages.
    #[command(subcommand)]
    Model(Model),
    /// Query local CSV and Parquet files with SQL.
    Sql(sql::Sql),
    /// Run a Python percent-format notebook on localhost.
    Notebook {
        #[arg(default_value = "untitled.py")]
        file: PathBuf,
        #[arg(long, default_value_t = 8888)]
        port: u16,
        #[command(flatten)]
        access: Access,
    },
    /// Serve a cluster dashboard on localhost.
    Console {
        #[arg(long, default_value = "/etc/aither/console.csv")]
        facts: PathBuf,
        #[arg(long, default_value_t = 8100)]
        port: u16,
        #[command(flatten)]
        access: Access,
    },
}

#[derive(Subcommand)]
enum Model {
    /// Make a run the next version of a model.
    Register {
        /// Lowercase letters, digits, - and _.
        name: String,
        #[command(flatten)]
        source: Source,
    },
    /// List the models.
    List {
        #[arg(long, default_value = "runs")]
        runs: PathBuf,
    },
    /// Show the versions, lineage and history of a model.
    Show {
        name: String,
        #[arg(long, default_value = "runs")]
        runs: PathBuf,
    },
    /// Move a version to another stage. This archives the version that has it.
    Promote {
        name: String,
        version: u32,
        /// none, staging, production or archived
        stage: Stage,
        #[arg(long, default_value = "runs")]
        runs: PathBuf,
    },
}

#[derive(Args)]
struct Train {
    /// UTF-8 CSV with a header and a text label column (up to 64 MiB).
    csv: PathBuf,
    #[arg(long, default_value = "target")]
    target: String,
    #[arg(long, default_value = "runs")]
    runs: PathBuf,
    #[arg(long, default_value_t = 300)]
    steps: usize,
    #[arg(long, default_value_t = 0.1)]
    rate: f32,
    #[arg(long, default_value_t = 7)]
    seed: u32,
    /// Number of rows to hold out for evaluation.
    #[arg(long, default_value_t = 30)]
    test: usize,
}

#[derive(Args)]
struct Source {
    #[arg(long, default_value = "runs")]
    runs: PathBuf,
    /// Use this run instead of the most recently saved one.
    #[arg(long)]
    run: Option<String>,
    /// Use the run of a registered model: NAME (in production), NAME@VERSION
    /// or NAME@staging.
    #[arg(long, conflicts_with = "run")]
    model: Option<String>,
}

impl Source {
    fn load(&self) -> Result<Run, Error> {
        if let Some(model) = &self.model {
            return Ok(Registry::new(&self.runs).load(model)?.1);
        }
        Ok(Run::load(&self.runs, self.run.as_deref())?)
    }
}

#[derive(Args)]
struct Access {
    /// Fixed URL-safe access token. By default a random token is generated.
    #[arg(long, conflicts_with = "open")]
    token: Option<String>,
    /// Disable token authentication. Only use behind an authenticated proxy.
    #[arg(long)]
    open: bool,
}

impl Access {
    fn resolve(self) -> Result<Option<String>, Error> {
        if self.open {
            return Ok(None);
        }
        if let Some(token) = self.token {
            if token.is_empty()
                || !token
                    .bytes()
                    .all(|c| c.is_ascii_alphanumeric() || b"._~-".contains(&c))
            {
                return Err("expected a nonempty URL-safe token".into());
            }
            return Ok(Some(token));
        }
        let mut random = [0; 32];
        getrandom::fill(&mut random)?;
        Ok(Some(
            random.iter().map(|byte| format!("{byte:02x}")).collect(),
        ))
    }
}

// File opens and stdin may block (e.g. a named pipe without a writer).
// Keep them off the executor so a timed-out read cannot stall shutdown.
fn read_input(path: Option<PathBuf>, limit: usize) -> Result<Vec<u8>, Error> {
    let (send, receive) = mpsc::sync_channel(1);
    std::thread::Builder::new().spawn(move || {
        let read = || -> io::Result<Vec<u8>> {
            let mut bytes = Vec::new();
            let cap = limit as u64 + 1;
            if let Some(path) = path {
                File::open(path)?.take(cap).read_to_end(&mut bytes)?;
            } else {
                io::stdin().lock().take(cap).read_to_end(&mut bytes)?;
            }
            if bytes.len() > limit {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("input exceeds {limit} bytes"),
                ));
            }
            Ok(bytes)
        };
        let _ = send.send(read());
    })?;
    Ok(receive.recv_timeout(Duration::from_secs(30))??)
}

#[derive(serde::Serialize)]
struct Summary<'a> {
    run: &'a str,
    train_rows: usize,
    test_rows: usize,
    accuracy: f32,
    classes: &'a [String],
    losses: &'a [f32],
}

fn print(value: &impl serde::Serialize) -> Result<(), Error> {
    let mut out = io::stdout().lock();
    serde_json::to_writer(&mut out, value)?;
    writeln!(out)?;
    Ok(())
}

fn train(args: Train) -> Result<(), Error> {
    let name = args.csv.display().to_string();
    let csv = read_input(Some(args.csv), CSV_LIMIT)?;
    let recipe = Recipe {
        target: args.target,
        test: args.test,
        seed: args.seed,
        steps: args.steps,
        rate: args.rate,
    };
    let run = recipe.train(&name, &csv)?;
    run.save(&args.runs)?;
    print(&Summary {
        run: &run.id,
        train_rows: run.params["train"].parse()?,
        test_rows: args.test,
        accuracy: run.metrics["accuracy"][0],
        classes: &run.classes,
        losses: &run.metrics["loss"],
    })
}

fn verify(csv: PathBuf, source: &Source) -> Result<(), Error> {
    let run = source.load()?;
    let report = run.verify(&read_input(Some(csv), CSV_LIMIT)?)?;
    print(&report)?;
    match report.outcome {
        Outcome::Identical | Outcome::WithinTolerance => Ok(()),
        Outcome::Different if report.same_build => {
            Err("the result differs: the same build must give identical bits".into())
        }
        Outcome::Different => Err("the result differs by more than the recorded tolerance".into()),
    }
}

fn model(command: Model) -> Result<(), Error> {
    #[derive(serde::Serialize)]
    struct Line {
        name: String,
        versions: usize,
        staging: Option<u32>,
        production: Option<u32>,
    }
    match command {
        Model::Register { name, source } => {
            let run = source.load()?;
            print(&Registry::new(&source.runs).register(&name, &run.id)?)
        }
        Model::List { runs } => {
            let models = Registry::new(&runs);
            let mut lines = Vec::new();
            for name in models.names()? {
                let entry = models.get(&name)?;
                let at = |stage| entry.at(stage).map(|v| v.version);
                lines.push(Line {
                    versions: entry.versions.len(),
                    staging: at(Stage::Staging),
                    production: at(Stage::Production),
                    name,
                });
            }
            print(&lines)
        }
        Model::Show { name, runs } => print(&Registry::new(&runs).get(&name)?),
        Model::Promote {
            name,
            version,
            stage,
            runs,
        } => print(&Registry::new(&runs).promote(&name, version, stage)?),
    }
}

async fn web(port: u16, access: Access) -> Result<(TcpListener, Option<String>), Error> {
    let token = access.resolve()?;
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, port)).await?;
    let address = listener.local_addr()?;
    match &token {
        Some(value) => eprintln!("http://{address}/?token={value}"),
        None => eprintln!("http://{address}/"),
    }
    Ok((listener, token))
}

fn execute(command: Command) -> Result<(), Error> {
    match command {
        Command::Run(args) => train(args)?,
        Command::Verify { csv, source } => verify(csv, &source)?,
        Command::Model(command) => model(command)?,
        Command::Predict(source) => {
            let run = source.load()?;
            let body = read_input(None, aither_serve::MAX_BODY_BYTES)?;
            let response = aither_serve::predict(&run, &body)?;
            io::stdout().lock().write_all(&response)?;
        }
        Command::Serve { source, port } => {
            let run = source.load()?;
            tokio::runtime::Runtime::new()?.block_on(async {
                let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, port)).await?;
                eprintln!("http://{}/predict", listener.local_addr()?);
                aither_serve::serve(listener, run).await
            })?;
        }
        Command::Sql(args) => tokio::runtime::Runtime::new()?.block_on(sql::run(args))?,
        Command::Notebook { file, port, access } => {
            tokio::runtime::Runtime::new()?.block_on(async {
                let (listener, token) = web(port, access).await?;
                aither_notebook::serve(listener, file, token).await
            })?;
        }
        Command::Console {
            facts,
            port,
            access,
        } => {
            tokio::runtime::Runtime::new()?.block_on(async {
                let (listener, token) = web(port, access).await?;
                aither_console::serve(listener, facts, token).await
            })?;
        }
    }
    Ok(())
}

fn main() -> ExitCode {
    let Some(command) = Cli::parse().command else {
        return match Cli::command().print_help() {
            Ok(()) => ExitCode::SUCCESS,
            Err(_) => ExitCode::FAILURE,
        };
    };
    match execute(command) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("aither: {error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    proptest! {
        #[test]
        fn token_cannot_inject_other_query_fields(token in "[a-z]{0,20}[&#?=][a-z]{0,20}") {
            let access = Access {token:Some(token),open:false};
            prop_assert!(access.resolve().is_err());
        }
    }
}
