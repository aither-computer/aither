use axum::body::Bytes;
use axum::routing::post;
use proptest::prelude::*;
use tokio::io::{AsyncReadExt, AsyncWriteExt, duplex};
use tokio::time::Instant;

use super::*;

// In-memory HTTP keeps the virtual clock independent of OS socket scheduling.
async fn exchange(request: &[u8]) -> Vec<u8> {
    let router = Router::new()
        .route("/", post(|body: Bytes| async move { body }))
        .layer(middleware::from_fn(read_body));
    let (mut client, server) = duplex(request.len().max(1024));
    client.write_all(request).await.unwrap();
    let (_running, stopping) = watch::channel(false);
    let task = tokio::spawn(connection(server, router, stopping));
    let mut reply = Vec::new();
    timeout(
        READ_TIMEOUT + Duration::from_secs(1),
        client.read_to_end(&mut reply),
    )
    .await
    .expect("server failed to close the connection")
    .unwrap();
    task.await.unwrap();
    reply
}

fn body(reply: &[u8], status: u16) -> &[u8] {
    assert!(reply.starts_with(format!("HTTP/1.1 {status} ").as_bytes()));
    let end = reply.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    &reply[end + 4..]
}

fn rejection(reply: &[u8], status: u16) {
    let json: serde_json::Value = serde_json::from_slice(body(reply, status)).unwrap();
    assert!(json["error"].is_string());
}

#[tokio::test(start_paused = true)]
async fn stalled_head_and_body_have_separate_deadlines() {
    let start = Instant::now();
    let head = exchange(b"POST / HTTP/1.1\r\nHost: loca").await;
    assert!(head.is_empty() || head.starts_with(b"HTTP/1.1 408 "));
    assert!(start.elapsed() >= READ_TIMEOUT);

    let start = Instant::now();
    let partial = exchange(b"POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nabc").await;
    rejection(&partial, 408);
    assert!(start.elapsed() >= READ_TIMEOUT);
}

#[tokio::test(start_paused = true)]
async fn excessive_headers_or_bodies_never_reach_the_handler() {
    let head = format!(
        "POST / HTTP/1.1\r\nX: {}\r\n\r\n",
        "a".repeat(MAX_HEADER_BYTES)
    );
    assert!(
        exchange(head.as_bytes())
            .await
            .starts_with(b"HTTP/1.1 431 ")
    );
    let size = MAX_BODY_BYTES + 1;
    let head = format!("POST / HTTP/1.1\r\nContent-Length: {size}\r\n\r\n");
    rejection(&exchange(head.as_bytes()).await, 413);
    let chunked = format!(
        "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n{size:x}\r\n{}\r\n0\r\n\r\n",
        "a".repeat(size)
    );
    rejection(&exchange(chunked.as_bytes()).await, 413);
}

proptest! {
    #[test]
    fn chunk_boundaries_do_not_change_the_body(
        chunks in prop::collection::vec(prop::collection::vec(any::<u8>(), 1..64), 1..8)
    ) {
        let mut request = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".to_vec();
        for chunk in &chunks {
            request.extend_from_slice(format!("{:x}\r\n", chunk.len()).as_bytes());
            request.extend_from_slice(chunk);
            request.extend_from_slice(b"\r\n");
        }
        request.extend_from_slice(b"0\r\n\r\n");
        let reply = tokio::runtime::Builder::new_current_thread()
            .enable_time()
            .start_paused(true)
            .build().unwrap()
            .block_on(exchange(&request));
        prop_assert_eq!(body(&reply, 200), chunks.concat());
    }
}

#[tokio::test(start_paused = true)]
async fn stopping_finishes_a_request_and_closes_idle_connections() {
    let router = Router::new()
        .route("/", post(|body: Bytes| async move { body }))
        .layer(middleware::from_fn(read_body));
    let (stop, stopping) = watch::channel(false);
    let start = |bytes: &'static [u8]| {
        let (mut client, server) = duplex(1024);
        let task = tokio::spawn(connection(server, router.clone(), stopping.clone()));
        async move {
            client.write_all(bytes).await.unwrap();
            (client, task)
        }
    };
    let (mut busy, _busy) = start(b"POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nab").await;
    let (mut idle, _idle) = start(b"").await;
    tokio::time::sleep(Duration::from_millis(1)).await;
    let begin = Instant::now();
    stop.send_replace(true);
    let mut reply = Vec::new();
    idle.read_to_end(&mut reply).await.unwrap();
    assert!(reply.is_empty() && begin.elapsed() < READ_TIMEOUT);
    busy.write_all(b"cde").await.unwrap();
    busy.read_to_end(&mut reply).await.unwrap();
    assert_eq!(body(&reply, 200), b"abcde");
}

#[tokio::test]
async fn stopping_waits_for_open_requests_and_then_returns() {
    let router = Router::new().route("/", post(|body: Bytes| async move { body }));
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (stop, stopped) = tokio::sync::oneshot::channel::<()>();
    let server = tokio::spawn(serve_until(listener, router, 1, async {
        let _ = stopped.await;
    }));
    let mut client = tokio::net::TcpStream::connect(addr).await.unwrap();
    client
        .write_all(b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 2\r\n\r\na")
        .await
        .unwrap();
    // The limit is one connection, so this one waits and is never served.
    let mut waiting = tokio::net::TcpStream::connect(addr).await.unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;
    stop.send(()).unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert!(!server.is_finished());
    assert!(tokio::net::TcpStream::connect(addr).await.is_err());
    client.write_all(b"b").await.unwrap();
    let mut reply = Vec::new();
    client.read_to_end(&mut reply).await.unwrap();
    assert_eq!(body(&reply, 200), b"ab");
    timeout(Duration::from_secs(5), server)
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    let mut rest = Vec::new();
    let _ = waiting.read_to_end(&mut rest).await;
    assert!(rest.is_empty());
}
