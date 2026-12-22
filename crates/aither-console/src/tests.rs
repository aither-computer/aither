use axum::body::{Body, to_bytes};
use axum::http::Request;
use proptest::prelude::*;
use tower::ServiceExt;

use super::*;

const FACTS: &str = "\
cluster,\"Pines, west\",exe,stable,2026-12-21
machine,main,pines-main,\"main,worker\",100.88.0.1
link,Notebook,/notebook/,Shared workspace
package,aither-console,0.1.0
";

async fn request(app: &Router, path: &str, expected: StatusCode) -> String {
    let req = Request::get(path).body(Body::empty()).unwrap();
    let response = app.clone().oneshot(req).await.unwrap();
    assert_eq!(response.status(), expected);
    let bytes = to_bytes(response.into_body(), 64 * 1024).await.unwrap();
    String::from_utf8(bytes.to_vec()).unwrap()
}

#[tokio::test]
async fn token_unlocks_both_links_and_addresses() {
    let dir = tempfile::tempdir().unwrap();
    let facts = dir.path().join("console.csv");
    std::fs::write(&facts, FACTS).unwrap();
    let app = routes(Console {
        facts,
        token: Some("one & two+".into()),
    });
    assert_eq!(request(&app, "/health", StatusCode::OK).await, "ok");
    for path in ["/", "/?token=wrong", "/?token=one+%26+two%2B&token=other"] {
        let page = request(&app, path, StatusCode::OK).await;
        assert!(page.contains("Pines, west") && page.contains("main,worker"));
        assert!(page.contains("name=\"token\""));
        assert!(!page.contains("100.88.0.1"));
        assert!(!page.contains("href=") && !page.contains("Shared workspace"));
    }
    let page = request(&app, "/?other=1&token=one%20%26%20two%2B", StatusCode::OK).await;
    assert!(page.contains("href=\"/notebook/?token=one+%26+two%2B\""));
    assert!(page.contains("100.88.0.1"));
    assert!(!page.contains("<form"));
}

#[tokio::test]
async fn open_proxy_sees_fresh_facts_but_never_forwards_a_visitors_token() {
    let dir = tempfile::tempdir().unwrap();
    let facts = dir.path().join("console.csv");
    let app = routes(Console {
        facts: facts.clone(),
        token: None,
    });
    let empty = request(&app, "/", StatusCode::OK).await;
    assert!(empty.contains("no machines"));
    std::fs::write(&facts, FACTS).unwrap();
    let page = request(&app, "/?token=visitor", StatusCode::OK).await;
    assert!(page.contains("href=\"/notebook/\""));
    assert!(page.contains("100.88.0.1") && page.contains("iris.py"));
    assert!(!page.contains("visitor") && !page.contains("?token="));
    std::fs::File::create(&facts)
        .unwrap()
        .set_len(MAX_FACTS + 1)
        .unwrap();
    request(&app, "/", StatusCode::SERVICE_UNAVAILABLE).await;
    assert_eq!(request(&app, "/health", StatusCode::OK).await, "ok");
}

#[test]
fn only_local_links_receive_tokens_and_facts_are_escaped() {
    let page = page::render(
        b"cluster,</title><script>bad(),exe,img,now\n\
          link,invalid-row,https://elsewhere.test/,bad\n\
          link,invalid-row,//elsewhere.test/,bad\n\
          link,invalid-row,/\\elsewhere.test/,bad\n\
          link,invalid-row,/\t/elsewhere.test/,bad\n\
          link,invalid-row,javascript:bad(),bad\n\
          link,invalid-row,/notebook/?token=extra,bad\n\
          link,Notebook,/notebook/,<img src=x>\n\
          machine,invalid-row,too,short\n\
          other,invalid-row\n\
          package,invalid-row,too,long\n\
          package,learn&track,0.1.0\n",
        Some("?token=secret"),
    );
    assert_eq!(page.matches("?token=secret").count(), 1);
    assert!(page.contains("/notebook/?token=secret"));
    assert!(page.contains("learn&amp;track"));
    assert!(page.contains("&lt;img src=x&gt;"));
    assert!(!page.contains("<script>") && !page.contains("invalid-row"));
}

proptest! {
    #[test]
    fn the_link_query_carries_exactly_the_unlocked_token(token in ".{1,64}") {
        let query = form_urlencoded::Serializer::new(String::new())
            .append_pair("token", &token)
            .finish();
        let suffix = link_suffix(Some(&token), &query).unwrap();
        let page = page::render(FACTS.as_bytes(), Some(&suffix));
        let href = page.split_once("href=\"/notebook/?").unwrap().1.split('"').next().unwrap();
        let mut params = form_urlencoded::parse(href.as_bytes());
        prop_assert_eq!(params.next(), Some(("token".into(), token.into())));
        prop_assert!(params.next().is_none());
    }
}
