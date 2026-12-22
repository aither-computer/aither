//! Compare servers with and without batching on the Iris model:
//!
//! ```sh
//! cargo run --release -p aither-serve --example batching
//! ```
//!
//! Pass addresses such as `127.0.0.1:8200` to compare running servers of this
//! model instead. Clients and servers share the machine, so the numbers say
//! which setting is better and not how fast a server can be.

use std::error::Error;
use std::future::pending;
use std::net::SocketAddr;
use std::time::{Duration, Instant};

use aither_serve::{Options, serve_models};
use aither_track::Recipe;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::task::JoinSet;

const ROUNDS: usize = 15;
const BATCHES: [usize; 3] = [1, 8, 32];

/// One request on its own connection, as the server requires.
async fn ask(address: SocketAddr, request: &[u8]) -> std::io::Result<Duration> {
    let started = Instant::now();
    let mut stream = TcpStream::connect(address).await?;
    stream.write_all(request).await?;
    let mut reply = Vec::new();
    stream.read_to_end(&mut reply).await?;
    assert!(reply.starts_with(b"HTTP/1.1 200"), "not an answer");
    Ok(started.elapsed())
}

/// Requests per second, and the median and p99 latency in microseconds.
async fn load(address: SocketAddr, body: &str, clients: usize, requests: usize) -> [f64; 3] {
    let request = format!(
        "POST /predict HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    );
    let started = Instant::now();
    let mut tasks = JoinSet::new();
    for _ in 0..clients {
        let request = request.clone();
        tasks.spawn(async move {
            let mut times = Vec::new();
            for _ in 0..requests / clients {
                times.push(ask(address, request.as_bytes()).await.unwrap());
            }
            times
        });
    }
    let mut times = tasks.join_all().await.concat();
    let rate = times.len() as f64 / started.elapsed().as_secs_f64();
    times.sort_unstable();
    let at = |share: usize| times[(times.len() - 1) * share / 100].as_secs_f64() * 1e6;
    [rate, at(50), at(99)]
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn Error>> {
    let mut servers: Vec<(String, SocketAddr)> = Vec::new();
    for address in std::env::args().skip(1) {
        servers.push((address.clone(), address.parse()?));
    }
    if servers.is_empty() {
        let csv = include_bytes!("../../../examples/iris.csv");
        for batch in BATCHES {
            let run = Recipe::default().train("iris", csv)?;
            let listener = TcpListener::bind("127.0.0.1:0").await?;
            servers.push((format!("batch {batch}"), listener.local_addr()?));
            let options = Options {
                batch,
                ..Options::default()
            };
            let models = vec![("iris".into(), run)];
            tokio::spawn(serve_models(listener, models, options, pending()));
        }
    }
    println!(
        "rows clients  server             requests/s   p50 us   p99 us   (medians of {ROUNDS})"
    );
    for (rows, requests) in [(1, 1600), (1000, 320)] {
        let body = "5.1,3.5,1.4,0.2\n".repeat(rows);
        for clients in [1, 8, 32] {
            // Alternate the servers, and start each round with another one.
            let mut results = vec![Vec::new(); servers.len()];
            for round in 0..=ROUNDS {
                for i in 0..servers.len() {
                    let i = (i + round) % servers.len();
                    let result = load(servers[i].1, &body, clients, requests).await;
                    // The first round only warms up.
                    if round > 0 {
                        results[i].push(result);
                    }
                }
            }
            for ((name, _), mut rounds) in servers.iter().zip(results) {
                let [rate, p50, p99] = [0, 1, 2].map(|k| {
                    rounds.sort_by(|a, b| a[k].total_cmp(&b[k]));
                    rounds[ROUNDS / 2][k]
                });
                println!("{rows:4} {clients:7}  {name:18} {rate:10.0} {p50:8.0} {p99:8.0}");
            }
        }
    }
    Ok(())
}
