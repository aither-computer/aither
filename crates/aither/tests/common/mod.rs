//! Run the real executable and talk to its services over raw sockets.
#![allow(dead_code)] // Each test file uses some of these.

use std::ffi::OsStr;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpStream;
use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::Duration;

use serde_json::Value;

pub const IRIS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../examples/iris.csv");
pub const FLOWERS: &[u8] = b"5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n";

pub fn aither() -> Command {
    Command::new(env!("CARGO_BIN_EXE_aither"))
}

/// Run a command with `--runs dir` and this standard input.
pub fn run(dir: &Path, args: &[&str], input: &[u8]) -> Output {
    let mut process = aither()
        .args(args)
        .arg("--runs")
        .arg(dir)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    // A command that takes no input may exit first.
    let _ = process.stdin.take().unwrap().write_all(input);
    process.wait_with_output().unwrap()
}

/// Run a command that must succeed, and parse what it prints.
pub fn json(dir: &Path, args: &[&str], input: &[u8]) -> Value {
    let output = run(dir, args, input);
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{args:?}: {stderr}");
    serde_json::from_slice(&output.stdout).unwrap()
}

/// Run a command that must fail with status 1, and return what it says.
pub fn failure(dir: &Path, args: &[&str]) -> String {
    let output = run(dir, args, b"");
    assert_eq!(output.status.code(), Some(1), "{args:?}");
    String::from_utf8(output.stderr).unwrap()
}

pub struct Server {
    pub process: Child,
    pub addr: String,
    /// The rest of the address that the service printed.
    pub path: String,
}

impl Server {
    /// Start a service on a free port. It prints its address once it listens.
    pub fn start(command: &mut Command) -> Self {
        let mut process = command
            .args(["--port", "0"])
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut line = String::new();
        BufReader::new(process.stderr.take().unwrap())
            .read_line(&mut line)
            .unwrap();
        let url = line.trim().strip_prefix("http://").expect(&line);
        let (addr, path) = url.split_once('/').unwrap();
        Self {
            process,
            addr: addr.into(),
            path: format!("/{path}"),
        }
    }

    pub fn serve(dir: &Path, args: impl IntoIterator<Item = impl AsRef<OsStr>>) -> Self {
        Self::start(aither().arg("serve").args(args).arg("--runs").arg(dir))
    }

    /// Send these bytes and read until the server closes the connection.
    pub fn exchange(&self, request: &[u8]) -> String {
        let mut stream = TcpStream::connect(&self.addr).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(30)))
            .unwrap();
        stream.write_all(request).unwrap();
        let mut reply = String::new();
        stream.read_to_string(&mut reply).unwrap();
        reply
    }

    /// Send a request and return the status and the body.
    pub fn request(&self, route: &str, headers: &str, body: &[u8]) -> (u16, String) {
        let head = format!(
            "{route} HTTP/1.1\r\nHost: {}\r\n{headers}Content-Length: {}\r\n\r\n",
            self.addr,
            body.len()
        );
        let reply = self.exchange(&[head.as_bytes(), body].concat());
        let (head, body) = reply.split_once("\r\n\r\n").expect(&reply);
        let status = head.split(' ').nth(1).unwrap().parse().unwrap();
        (status, body.into())
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}
