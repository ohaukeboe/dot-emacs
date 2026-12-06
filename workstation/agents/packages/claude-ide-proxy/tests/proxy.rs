//! End-to-end tests of claude-ide-proxy (specs/028 research R17): the built
//! binary between a fake Claude (a WebSocket client) and a fake owner Emacs
//! (a WebSocket server that answers every request but "slow"). Ports the
//! scenario of the spike selftest.py.

use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tokio::{
    net::{TcpListener, TcpStream},
    task::{JoinHandle, JoinSet},
    time::{sleep, timeout, Instant},
};
use tokio_tungstenite::{
    accept_hdr_async, connect_async,
    tungstenite::{
        client::IntoClientRequest,
        handshake::server::{ErrorResponse, Request, Response},
        http::HeaderValue,
        Error as WsError, Message,
    },
    MaybeTlsStream, WebSocketStream,
};

const TOKEN: &str = "0123456789abcdef0123456789abcdef";
const NOT_CONNECTED: &str = "Emacs is not connected";

type Client = WebSocketStream<MaybeTlsStream<TcpStream>>;

fn free_port() -> u16 {
    std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port()
}

fn scratch_dir() -> PathBuf {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let dir = std::env::temp_dir().join(format!(
        "claude-ide-proxy-test-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::SeqCst)
    ));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

async fn wait_until(within: Duration, mut done: impl FnMut() -> bool) -> bool {
    let end = Instant::now() + within;
    while Instant::now() < end {
        if done() {
            return true;
        }
        sleep(Duration::from_millis(20)).await;
    }
    done()
}

// ---------------------------------------------------------------------------
// The proxy under test

struct Proxy {
    child: tokio::process::Child,
    port: u16,
    log: PathBuf,
}

impl Proxy {
    /// Starts the proxy and waits for its "listening" line. A port that
    /// another test took between `free_port` and the proxy's bind shows as
    /// "cannot listen"; then it starts again on another port. A plain connect
    /// as the readiness check could reach that other test's server instead.
    async fn start(upstream: u16, parent: u32) -> Proxy {
        for _ in 0..5 {
            if let Some(proxy) = Proxy::try_start(upstream, parent).await {
                return proxy;
            }
        }
        panic!("the proxy never listened");
    }

    async fn try_start(upstream: u16, parent: u32) -> Option<Proxy> {
        let dir = scratch_dir();
        let token = dir.join("token");
        std::fs::write(&token, format!("{TOKEN}\n")).unwrap();
        let log = dir.join("proxy.log");
        let port = free_port();
        let mut child = tokio::process::Command::new(env!("CARGO_BIN_EXE_claude-ide-proxy"))
            .arg("--listen")
            .arg(port.to_string())
            .arg("--upstream")
            .arg(upstream.to_string())
            .arg("--token-file")
            .arg(&token)
            .arg("--parent")
            .arg(parent.to_string())
            .arg("--log")
            .arg(&log)
            .kill_on_drop(true)
            .spawn()
            .unwrap();
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            let text = std::fs::read_to_string(&log).unwrap_or_default();
            if text.contains("listening on") {
                return Some(Proxy { child, port, log });
            }
            if text.contains("cannot listen") || child.try_wait().unwrap().is_some() {
                let _ = child.kill().await;
                return None;
            }
            assert!(
                Instant::now() < deadline,
                "the proxy never listened on {port}"
            );
            sleep(Duration::from_millis(20)).await;
        }
    }

    /// A proxy whose parent is this test process, which outlives it.
    async fn start_here(upstream: u16) -> Proxy {
        Proxy::start(upstream, std::process::id()).await
    }

    fn log_text(&self) -> String {
        std::fs::read_to_string(&self.log).unwrap_or_default()
    }

    /// Claude: the right token and subprotocol mcp.
    async fn claude(&self) -> Client {
        let (ws, protocol) = connect(self.port, Some(TOKEN)).await.expect("handshake");
        assert_eq!(
            protocol.as_deref(),
            Some("mcp"),
            "the proxy answers with subprotocol mcp"
        );
        ws
    }
}

async fn connect(port: u16, token: Option<&str>) -> Result<(Client, Option<String>), WsError> {
    let mut request = format!("ws://127.0.0.1:{port}")
        .into_client_request()
        .unwrap();
    let headers = request.headers_mut();
    headers.insert("sec-websocket-protocol", HeaderValue::from_static("mcp"));
    if let Some(token) = token {
        headers.insert(
            "x-claude-code-ide-authorization",
            HeaderValue::from_str(token).unwrap(),
        );
    }
    let (ws, response) = connect_async(request).await?;
    let protocol = response
        .headers()
        .get("sec-websocket-protocol")
        .and_then(|v| v.to_str().ok())
        .map(str::to_owned);
    Ok((ws, protocol))
}

async fn send(ws: &mut Client, message: Value) {
    ws.send(Message::text(message.to_string())).await.unwrap();
}

/// The next text frame within the time, or None.
async fn recv(ws: &mut Client, within: Duration) -> Option<Value> {
    let end = Instant::now() + within;
    loop {
        match timeout(end.saturating_duration_since(Instant::now()), ws.next()).await {
            Err(_) => return None,
            Ok(Some(Ok(Message::Text(text)))) => {
                return Some(serde_json::from_str(text.as_str()).unwrap())
            }
            Ok(Some(Ok(_))) => continue,
            Ok(other) => panic!("Claude's connection ended: {other:?}"),
        }
    }
}

fn request(id: u64, method: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": method, "params": {}})
}

fn assert_not_connected(answer: Option<Value>, id: u64) {
    let answer = answer.expect("an answer");
    assert_eq!(
        answer["id"],
        json!(id),
        "the error carries the request's id: {answer}"
    );
    assert_eq!(answer["error"]["message"], json!(NOT_CONNECTED), "{answer}");
}

fn assert_answered(answer: Option<Value>, id: u64, method: &str) {
    let answer = answer.expect("an answer");
    assert_eq!(answer["id"], json!(id), "{answer}");
    assert_eq!(answer["result"]["method"], json!(method), "{answer}");
}

// ---------------------------------------------------------------------------
// The fake owner Emacs: an IDE server on the upstream port

#[derive(Debug, Clone)]
struct Conn {
    token: Option<String>,
    protocol: Option<String>,
    messages: Vec<Value>,
}

type Seen = Arc<Mutex<Vec<Conn>>>;

struct FakeEmacs {
    port: u16,
    seen: Seen,
    task: JoinHandle<()>,
}

impl FakeEmacs {
    async fn start(port: u16) -> FakeEmacs {
        let listener = TcpListener::bind(("127.0.0.1", port)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let seen: Seen = Arc::default();
        let shared = seen.clone();
        let task = tokio::spawn(async move {
            // Dropped with this task, which ends every connection.
            let mut connections = JoinSet::new();
            while let Ok((stream, _)) = listener.accept().await {
                connections.spawn(serve(stream, shared.clone()));
            }
        });
        FakeEmacs { port, seen, task }
    }

    async fn stop(self) {
        self.task.abort();
        let _ = self.task.await;
    }

    fn conns(&self) -> Vec<Conn> {
        self.seen.lock().unwrap().clone()
    }

    fn received(&self, method: &str) -> bool {
        self.conns()
            .iter()
            .flat_map(|c| c.messages.iter())
            .any(|m| m["method"] == json!(method))
    }
}

async fn serve(stream: TcpStream, seen: Seen) {
    let mut headers = (None, None);
    let accepted = accept_hdr_async(
        stream,
        |request: &Request, mut response: Response| -> Result<Response, ErrorResponse> {
            let header = |name: &str| {
                request
                    .headers()
                    .get(name)
                    .and_then(|v| v.to_str().ok())
                    .map(str::to_owned)
            };
            headers = (
                header("x-claude-code-ide-authorization"),
                header("sec-websocket-protocol"),
            );
            response
                .headers_mut()
                .insert("sec-websocket-protocol", HeaderValue::from_static("mcp"));
            Ok(response)
        },
    )
    .await;
    let Ok(mut ws) = accepted else { return };
    let index = {
        let mut seen = seen.lock().unwrap();
        seen.push(Conn {
            token: headers.0,
            protocol: headers.1,
            messages: Vec::new(),
        });
        seen.len() - 1
    };
    while let Some(Ok(message)) = ws.next().await {
        let Message::Text(text) = message else {
            continue;
        };
        let message: Value = serde_json::from_str(text.as_str()).unwrap();
        seen.lock().unwrap()[index].messages.push(message.clone());
        let (Some(id), Some(method)) = (message.get("id"), message["method"].as_str()) else {
            continue;
        };
        if method == "slow" {
            continue;
        }
        let answer = json!({"jsonrpc": "2.0", "id": id, "result": {"method": method}});
        if ws.send(Message::text(answer.to_string())).await.is_err() {
            break;
        }
    }
}

// ---------------------------------------------------------------------------
// Tests

#[tokio::test]
async fn handshake_without_or_with_wrong_token_is_refused_with_401() {
    let emacs = FakeEmacs::start(0).await;
    let proxy = Proxy::start_here(emacs.port).await;
    for token in [None, Some("ffffffffffffffffffffffffffffffff"), Some("0123")] {
        match connect(proxy.port, token).await {
            Err(WsError::Http(response)) => assert_eq!(response.status(), 401, "token {token:?}"),
            other => panic!("token {token:?}: expected 401, got {:?}", other.map(|_| ())),
        }
    }
    assert!(
        emacs.conns().is_empty(),
        "a refused Claude opens no upstream"
    );
}

#[tokio::test]
async fn request_is_relayed_and_answered_with_mcp_on_both_sides() {
    let emacs = FakeEmacs::start(0).await;
    let proxy = Proxy::start_here(emacs.port).await;
    let mut claude = proxy.claude().await;
    assert!(wait_until(Duration::from_secs(3), || !emacs.conns().is_empty()).await);
    send(&mut claude, request(1, "tools/call")).await;
    assert_answered(
        recv(&mut claude, Duration::from_secs(3)).await,
        1,
        "tools/call",
    );
    let conn = &emacs.conns()[0];
    assert_eq!(
        conn.protocol.as_deref(),
        Some("mcp"),
        "the proxy dials with subprotocol mcp"
    );
    assert_eq!(
        conn.token.as_deref(),
        Some(TOKEN),
        "the proxy dials with the token"
    );
}

#[tokio::test]
async fn with_no_upstream_a_request_is_answered_at_once_with_an_error() {
    let proxy = Proxy::start_here(free_port()).await;
    let mut claude = proxy.claude().await;
    // A notification has nowhere to go and is dropped without an answer.
    send(
        &mut claude,
        json!({"jsonrpc": "2.0", "method": "notifications/initialized"}),
    )
    .await;
    let started = Instant::now();
    send(&mut claude, request(7, "tools/call")).await;
    assert_not_connected(recv(&mut claude, Duration::from_secs(1)).await, 7);
    assert!(
        started.elapsed() < Duration::from_millis(500),
        "answered at once"
    );
    assert_eq!(recv(&mut claude, Duration::from_millis(300)).await, None);
}

#[tokio::test]
async fn a_request_in_flight_when_the_upstream_goes_gets_the_error() {
    let emacs = FakeEmacs::start(0).await;
    let proxy = Proxy::start_here(emacs.port).await;
    let mut claude = proxy.claude().await;
    assert!(wait_until(Duration::from_secs(3), || !emacs.conns().is_empty()).await);
    send(&mut claude, request(3, "slow")).await;
    assert!(wait_until(Duration::from_secs(3), || emacs.received("slow")).await);
    emacs.stop().await;
    assert_not_connected(recv(&mut claude, Duration::from_secs(2)).await, 3);
}

#[tokio::test]
async fn after_the_upstream_returns_the_proxy_redials_and_replays_ide_connected_first() {
    let emacs = FakeEmacs::start(0).await;
    let port = emacs.port;
    let proxy = Proxy::start_here(port).await;
    let mut claude = proxy.claude().await;
    let ide_connected = json!({"jsonrpc": "2.0", "method": "ide_connected", "params": {"pid": 42}});
    send(&mut claude, ide_connected.clone()).await;
    assert!(wait_until(Duration::from_secs(3), || emacs.received("ide_connected")).await);
    emacs.stop().await;

    // The gap: requests fail at once.
    sleep(Duration::from_millis(200)).await;
    send(&mut claude, request(8, "tools/call")).await;
    assert_not_connected(recv(&mut claude, Duration::from_secs(1)).await, 8);

    let emacs = FakeEmacs::start(port).await;
    let back = Instant::now();
    assert!(
        wait_until(Duration::from_secs(2), || emacs
            .conns()
            .first()
            .is_some_and(|c| !c.messages.is_empty()))
        .await,
        "the proxy redials within 2 s and sends ide_connected"
    );
    assert!(back.elapsed() <= Duration::from_secs(2));
    assert_eq!(
        emacs.conns()[0].messages[0],
        ide_connected,
        "ide_connected comes first"
    );

    send(&mut claude, request(9, "tools/call")).await;
    assert_answered(
        recv(&mut claude, Duration::from_secs(3)).await,
        9,
        "tools/call",
    );
}

#[tokio::test]
async fn initialize_with_no_upstream_waits_for_one_and_is_relayed() {
    let port = free_port();
    let proxy = Proxy::start_here(port).await;
    let mut claude = proxy.claude().await;
    send(&mut claude, request(1, "initialize")).await;
    assert_eq!(
        recv(&mut claude, Duration::from_secs(1)).await,
        None,
        "held, not refused"
    );
    let _emacs = FakeEmacs::start(port).await;
    assert_answered(
        recv(&mut claude, Duration::from_secs(4)).await,
        1,
        "initialize",
    );
}

#[tokio::test]
async fn initialize_with_no_upstream_for_10_s_gets_the_error() {
    let proxy = Proxy::start_here(free_port()).await;
    let mut claude = proxy.claude().await;
    send(&mut claude, request(2, "initialize")).await;
    assert_eq!(
        recv(&mut claude, Duration::from_secs(9)).await,
        None,
        "held for 10 s"
    );
    assert_not_connected(recv(&mut claude, Duration::from_secs(2)).await, 2);
}

#[tokio::test]
async fn the_proxy_exits_within_2_s_once_its_parent_is_gone() {
    let mut parent = std::process::Command::new("sleep")
        .arg("300")
        .spawn()
        .unwrap();
    let mut proxy = Proxy::start(free_port(), parent.id()).await;
    parent.kill().unwrap();
    parent.wait().unwrap();
    let status = timeout(Duration::from_secs(2), proxy.child.wait())
        .await
        .expect("the proxy still runs 2 s after its parent ended")
        .unwrap();
    assert!(status.success(), "{status}");
    assert!(proxy.log_text().contains("parent"));
}

#[tokio::test]
async fn each_event_is_one_timestamped_line_in_the_log() {
    let proxy = Proxy::start_here(free_port()).await;
    let mut claude = proxy.claude().await;
    send(&mut claude, request(5, "tools/call")).await;
    assert_not_connected(recv(&mut claude, Duration::from_secs(1)).await, 5);
    assert!(matches!(
        connect(proxy.port, None).await,
        Err(WsError::Http(_))
    ));
    drop(claude);
    sleep(Duration::from_millis(300)).await;

    let log = proxy.log_text();
    let lines: Vec<&str> = log.lines().collect();
    for line in &lines {
        // 2026-12-06T12:34:56.789Z event
        let bytes = line.as_bytes();
        assert!(
            bytes.len() > 25
                && bytes[4] == b'-'
                && bytes[7] == b'-'
                && bytes[10] == b'T'
                && bytes[13] == b':'
                && bytes[16] == b':'
                && line[..24].ends_with('Z')
                && bytes[24] == b' ',
            "not an ISO 8601 time and an event: {line:?}"
        );
    }
    let count = |what: &str| lines.iter().filter(|l| l.contains(what)).count();
    assert_eq!(count("listening on"), 1, "{log}");
    assert_eq!(count("claude connected"), 1, "{log}");
    assert_eq!(
        count("not reachable"),
        1,
        "a failing redial is logged once: {log}"
    );
    assert_eq!(count(NOT_CONNECTED), 1, "{log}");
    assert_eq!(count("401"), 1, "{log}");
    assert_eq!(count("claude disconnected"), 1, "{log}");
}
