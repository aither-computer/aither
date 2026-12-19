//! The `aither` binary. Commands arrive with `cli-01`; for now it reports
//! its version.

use std::process::ExitCode;

const USAGE: &str = "usage: aither [--version | --help]";

/// What the command line asks for.
#[derive(Debug, PartialEq, Eq)]
enum Command {
    Version,
    Help,
    Unknown(String),
}

/// Reads the command from the arguments after the program name.
fn parse<I: IntoIterator<Item = String>>(args: I) -> Command {
    match args.into_iter().next().as_deref() {
        Some("--version" | "-V") => Command::Version,
        None | Some("--help" | "-h") => Command::Help,
        Some(other) => Command::Unknown(other.to_owned()),
    }
}

fn main() -> ExitCode {
    match parse(std::env::args().skip(1)) {
        Command::Version => {
            println!("aither {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        Command::Help => {
            println!("{USAGE}");
            ExitCode::SUCCESS
        }
        Command::Unknown(arg) => {
            eprintln!("aither: unknown argument {arg:?}\n{USAGE}");
            ExitCode::from(2)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| (*s).to_owned()).collect()
    }

    #[test]
    fn no_argument_asks_for_help() {
        assert_eq!(parse(args(&[])), Command::Help);
    }

    #[test]
    fn version_flags() {
        assert_eq!(parse(args(&["--version"])), Command::Version);
        assert_eq!(parse(args(&["-V"])), Command::Version);
    }

    #[test]
    fn unknown_argument_is_reported() {
        assert_eq!(parse(args(&["train"])), Command::Unknown("train".into()));
    }
}
