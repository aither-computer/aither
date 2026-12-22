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
    let task = tokio::spawn(connection(server, router));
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
