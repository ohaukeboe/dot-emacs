//! claude-ide-proxy: the IDE proxy of remote Claude sessions
//! (specs/028-remote-claude-sessions, research R17).
//!
//! Claude Code connects its IDE WebSocket to this proxy, on the instance's own
//! machine, and the proxy relays it to the owner Emacs's IDE server on the
//! upstream port. The upstream may go and come back (take-up, a network
//! loss); Claude's connection stays open, requests made while there is no
//! upstream are answered at once with a JSON-RPC error, and the last
//! ide_connected notification is replayed to every new upstream.

use std::{
    collections::HashMap,
    fs::{File, OpenOptions},
    io::Write,
    net::SocketAddr,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use subtle::ConstantTimeEq;
use tokio::{
    net::{TcpListener, TcpStream},
    sync::mpsc,
    time::{self, Instant, MissedTickBehavior},
};
use tokio_tungstenite::{
    accept_hdr_async, connect_async,
    tungstenite::{
        client::IntoClientRequest,
        handshake::server::{ErrorResponse, Request, Response},
        http::{self, HeaderValue, StatusCode},
        Message,
    },
    MaybeTlsStream, WebSocketStream,
};

const AUTH_HEADER: &str = "x-claude-code-ide-authorization";
const PROTOCOL_HEADER: &str = "sec-websocket-protocol";
const PROTOCOL: &str = "mcp";
const NOT_CONNECTED: &str = "Emacs is not connected";
/// JSON-RPC "server error" range.
const NOT_CONNECTED_CODE: i64 = -32000;
/// How long an initialize with no upstream waits for one.
const INITIALIZE_WAIT: Duration = Duration::from_secs(10);
const PING_EVERY: Duration = Duration::from_secs(10);
/// An upstream that sent nothing, not even a pong, for this long is lost.
const SILENCE_LIMIT: Duration = Duration::from_secs(25);
const DIAL_TIMEOUT: Duration = Duration::from_secs(5);
const PARENT_CHECK: Duration = Duration::from_millis(250);

const USAGE: &str = "usage: claude-ide-proxy --listen <port> --upstream <port> \
--token-file <path> --parent <pid> --log <path> [--retry <seconds>]";

struct Args {
    listen: u16,
    upstream: u16,
    token_file: PathBuf,
    parent: u32,
    log: PathBuf,
    retry: Duration,
}

fn parse_args(mut it: impl Iterator<Item = String>) -> Result<Args, String> {
    fn value(it: &mut impl Iterator<Item = String>, flag: &str) -> Result<String, String> {
        it.next().ok_or_else(|| format!("{flag} needs a value"))
    }
    fn number<T: std::str::FromStr>(s: String, flag: &str) -> Result<T, String> {
        s.parse()
            .map_err(|_| format!("{flag}: not a valid number: {s}"))
    }
    let (mut listen, mut upstream, mut token_file, mut parent, mut log) =
        (None, None, None, None, None);
    let mut retry = Duration::from_millis(1500);
    while let Some(flag) = it.next() {
        match flag.as_str() {
            "--listen" => listen = Some(number(value(&mut it, &flag)?, &flag)?),
            "--upstream" => upstream = Some(number(value(&mut it, &flag)?, &flag)?),
            "--token-file" => token_file = Some(PathBuf::from(value(&mut it, &flag)?)),
            "--parent" => parent = Some(number(value(&mut it, &flag)?, &flag)?),
            "--log" => log = Some(PathBuf::from(value(&mut it, &flag)?)),
            "--retry" => {
                let secs: f64 = number(value(&mut it, &flag)?, &flag)?;
                if !(secs.is_finite() && secs > 0.0) {
                    return Err(format!("--retry must be a positive number of seconds"));
                }
                retry = Duration::from_secs_f64(secs);
            }
            other => return Err(format!("unknown argument: {other}")),
        }
    }
    let missing = |name: &str| format!("{name} is required");
    Ok(Args {
        listen: listen.ok_or_else(|| missing("--listen"))?,
        upstream: upstream.ok_or_else(|| missing("--upstream"))?,
        token_file: token_file.ok_or_else(|| missing("--token-file"))?,
        parent: parent.ok_or_else(|| missing("--parent"))?,
        log: log.ok_or_else(|| missing("--log"))?,
        retry,
    })
}

/// The --log file: one line per event, each starting with an ISO 8601 time.
#[derive(Clone)]
struct Log(Arc<Mutex<File>>);

impl Log {
    fn open(path: &Path) -> std::io::Result<Log> {
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .mode(0o600)
            .open(path)?;
        Ok(Log(Arc::new(Mutex::new(file))))
    }

    fn line(&self, event: impl AsRef<str>) {
        // One write per line, so lines never interleave.
        let text = format!("{} {}\n", iso8601_now(), event.as_ref().replace('\n', " "));
        if let Ok(mut file) = self.0.lock() {
            let _ = file.write_all(text.as_bytes());
        }
    }
}

fn iso8601_now() -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    let secs = now.as_secs() as i64;
    let (year, month, day) = civil_from_days(secs.div_euclid(86_400));
    let rem = secs.rem_euclid(86_400);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}.{:03}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60,
        now.subsec_millis()
    )
}

/// Days since 1970-01-01 to a proleptic Gregorian date (Howard Hinnant's
/// algorithm).
fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = (if mp < 10 { mp + 3 } else { mp - 9 }) as u32;
    let year = yoe + era * 400 + i64::from(month <= 2);
    (year, month, day)
}

/// Whether the process the proxy serves (Claude, the launcher's $$) is still
/// there. A zombie counts as gone.
fn parent_alive(pid: u32) -> bool {
    if Path::new("/proc/self/stat").exists() {
        match std::fs::read_to_string(format!("/proc/{pid}/stat")) {
            Ok(stat) => stat
                .rsplit_once(')')
                .map(|(_, rest)| !rest.trim_start().starts_with('Z'))
                .unwrap_or(true),
            Err(_) => false,
        }
    } else {
        std::process::Command::new("kill")
            .args(["-0", &pid.to_string()])
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .map(|status| status.success())
            .unwrap_or(false)
    }
}

struct Shared {
    token: String,
    token_header: HeaderValue,
    upstream: u16,
    retry: Duration,
    log: Log,
}

fn main() {
    let args = match parse_args(std::env::args().skip(1)) {
        Ok(args) => args,
        Err(err) => {
            eprintln!("claude-ide-proxy: {err}\n{USAGE}");
            std::process::exit(2);
        }
    };
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime");
    let code = runtime.block_on(run(args));
    std::process::exit(code);
}

async fn run(args: Args) -> i32 {
    let log = match Log::open(&args.log) {
        Ok(log) => log,
        Err(err) => {
            eprintln!(
                "claude-ide-proxy: cannot open log {}: {err}",
                args.log.display()
            );
            return 1;
        }
    };
    let token = match std::fs::read_to_string(&args.token_file) {
        Ok(text) => text.trim().to_owned(),
        Err(err) => {
            log.line(format!(
                "cannot read token file {}: {err}",
                args.token_file.display()
            ));
            return 1;
        }
    };
    let token_header = match HeaderValue::from_str(&token) {
        Ok(value) if !token.is_empty() => value,
        _ => {
            log.line(format!(
                "token file {} holds no usable token",
                args.token_file.display()
            ));
            return 1;
        }
    };
    let listener = match TcpListener::bind(("127.0.0.1", args.listen)).await {
        Ok(listener) => listener,
        Err(err) => {
            log.line(format!("cannot listen on 127.0.0.1:{}: {err}", args.listen));
            return 1;
        }
    };
    log.line(format!(
        "listening on 127.0.0.1:{}, upstream 127.0.0.1:{}, parent {}",
        args.listen, args.upstream, args.parent
    ));
    let shared = Arc::new(Shared {
        token,
        token_header,
        upstream: args.upstream,
        retry: args.retry,
        log: log.clone(),
    });
    let mut watch = time::interval(PARENT_CHECK);
    loop {
        tokio::select! {
            _ = watch.tick() => {
                if !parent_alive(args.parent) {
                    log.line(format!("parent {} gone, exiting", args.parent));
                    return 0;
                }
            }
            accepted = listener.accept() => match accepted {
                Ok((stream, peer)) => {
                    tokio::spawn(serve_client(shared.clone(), stream, peer));
                }
                Err(err) => log.line(format!("accept failed: {err}")),
            },
        }
    }
}

fn refusal(status: StatusCode, text: &str) -> ErrorResponse {
    let mut response = http::Response::new(Some(text.to_owned()));
    *response.status_mut() = status;
    response
}

fn offers_mcp(request: &Request) -> bool {
    request
        .headers()
        .get_all(PROTOCOL_HEADER)
        .iter()
        .filter_map(|value| value.to_str().ok())
        .flat_map(|value| value.split(','))
        .any(|protocol| protocol.trim() == PROTOCOL)
}

/// One Claude connection, for its whole life.
async fn serve_client(shared: Arc<Shared>, stream: TcpStream, peer: SocketAddr) {
    let log = shared.log.clone();
    let mut refused: Option<&'static str> = None;
    let check = |request: &Request, mut response: Response| -> Result<Response, ErrorResponse> {
        let presented = request
            .headers()
            .get(AUTH_HEADER)
            .map(|value| value.as_bytes())
            .unwrap_or_default();
        if !bool::from(presented.ct_eq(shared.token.as_bytes())) {
            refused = Some("missing or wrong token, answered 401");
            return Err(refusal(StatusCode::UNAUTHORIZED, "Unauthorized"));
        }
        if !offers_mcp(request) {
            refused = Some("subprotocol mcp not offered, answered 400");
            return Err(refusal(StatusCode::BAD_REQUEST, "subprotocol mcp required"));
        }
        response
            .headers_mut()
            .insert(PROTOCOL_HEADER, HeaderValue::from_static(PROTOCOL));
        Ok(response)
    };
    let ws = match accept_hdr_async(stream, check).await {
        Ok(ws) => ws,
        Err(err) => {
            match refused {
                Some(why) => log.line(format!("handshake from {peer} refused: {why}")),
                None => log.line(format!("handshake from {peer} failed: {err}")),
            }
            return;
        }
    };
    log.line(format!("claude connected from {peer}"));

    let (mut client_sink, mut client_stream) = ws.split();
    let (to_client, mut to_client_rx) = mpsc::unbounded_channel::<Message>();
    let writer = tokio::spawn(async move {
        while let Some(message) = to_client_rx.recv().await {
            if client_sink.send(message).await.is_err() {
                break;
            }
        }
        let _ = client_sink.close().await;
    });

    let (events_tx, mut events) = mpsc::unbounded_channel::<UpEvent>();
    let mut session = Session {
        shared: shared.clone(),
        to_client,
        events_tx,
        upstream: None,
        generation: 0,
        dialing: false,
        down_logged: false,
        pending: HashMap::new(),
        held: Vec::new(),
        ide_connected: None,
    };
    session.dial();
    let mut redial = time::interval(shared.retry);
    redial.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut hold_check = time::interval(Duration::from_millis(100));

    loop {
        tokio::select! {
            incoming = client_stream.next() => match incoming {
                Some(Ok(Message::Text(text))) => session.from_client(text.as_str()),
                Some(Ok(Message::Close(_))) | Some(Err(_)) | None => break,
                Some(Ok(_)) => {}
            },
            Some(event) = events.recv() => session.on_upstream(event),
            _ = redial.tick() => {
                if session.upstream.is_none() && !session.dialing {
                    session.dial();
                }
            }
            _ = hold_check.tick() => session.expire_held(),
        }
    }
    log.line("claude disconnected");
    // Dropping the session closes its upstream and the client writer.
    drop(session);
    let _ = time::timeout(Duration::from_secs(1), writer).await;
}

type Upstream = WebSocketStream<MaybeTlsStream<TcpStream>>;

enum UpEvent {
    Connected(u64, mpsc::UnboundedSender<Message>),
    Failed(u64, String),
    Text(u64, String),
    Lost(u64, String),
}

struct Held {
    deadline: Instant,
    id: Value,
    text: String,
}

struct Session {
    shared: Arc<Shared>,
    to_client: mpsc::UnboundedSender<Message>,
    events_tx: mpsc::UnboundedSender<UpEvent>,
    /// The live upstream: its generation and its writer.
    upstream: Option<(u64, mpsc::UnboundedSender<Message>)>,
    generation: u64,
    dialing: bool,
    /// Whether "no upstream" is already in the log, so a failing redial
    /// every --retry seconds is logged once.
    down_logged: bool,
    /// Requests relayed upstream and not answered yet, by JSON id.
    pending: HashMap<String, (Value, String)>,
    /// initialize requests waiting for an upstream.
    held: Vec<Held>,
    /// The last ide_connected notification from Claude, as it came.
    ide_connected: Option<String>,
}

fn not_connected(id: &Value) -> String {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "error": {"code": NOT_CONNECTED_CODE, "message": NOT_CONNECTED},
    })
    .to_string()
}

impl Session {
    fn log(&self, event: impl AsRef<str>) {
        self.shared.log.line(event);
    }

    fn is_current(&self, generation: u64) -> bool {
        matches!(&self.upstream, Some((live, _)) if *live == generation)
    }

    fn answer_not_connected(&self, id: &Value, method: &str) {
        let _ = self.to_client.send(Message::text(not_connected(id)));
        self.log(format!("request {id} ({method}) answered: {NOT_CONNECTED}"));
    }

    fn from_client(&mut self, text: &str) {
        let parsed: Option<Value> = serde_json::from_str(text).ok();
        let method = parsed
            .as_ref()
            .and_then(|v| v.get("method"))
            .and_then(Value::as_str)
            .map(str::to_owned);
        let id = parsed
            .as_ref()
            .and_then(|v| v.get("id"))
            .filter(|id| !id.is_null())
            .cloned();
        if id.is_none() && method.as_deref() == Some("ide_connected") {
            self.ide_connected = Some(text.to_owned());
        }
        if let Some((_, upstream)) = &self.upstream {
            if let (Some(id), Some(method)) = (&id, &method) {
                self.pending
                    .insert(id.to_string(), (id.clone(), method.clone()));
            }
            let _ = upstream.send(Message::text(text.to_owned()));
            return;
        }
        match (id, method) {
            (Some(id), Some(method)) if method == "initialize" => {
                self.log(format!(
                    "request {id} (initialize) held until Emacs connects"
                ));
                self.held.push(Held {
                    deadline: Instant::now() + INITIALIZE_WAIT,
                    id,
                    text: text.to_owned(),
                });
                if !self.dialing {
                    self.dial();
                }
            }
            (Some(id), Some(method)) => self.answer_not_connected(&id, &method),
            // Notifications and answers have nowhere to go.
            _ => {}
        }
    }

    fn expire_held(&mut self) {
        let now = Instant::now();
        let (expired, waiting): (Vec<Held>, Vec<Held>) =
            self.held.drain(..).partition(|held| held.deadline <= now);
        self.held = waiting;
        for held in expired {
            self.answer_not_connected(&held.id, "initialize");
        }
    }

    fn dial(&mut self) {
        self.dialing = true;
        self.generation += 1;
        let generation = self.generation;
        let shared = self.shared.clone();
        let events = self.events_tx.clone();
        tokio::spawn(async move {
            match time::timeout(DIAL_TIMEOUT, connect_upstream(&shared)).await {
                Ok(Ok(ws)) => run_upstream(generation, ws, events).await,
                Ok(Err(err)) => {
                    let _ = events.send(UpEvent::Failed(generation, err));
                }
                Err(_) => {
                    let _ = events.send(UpEvent::Failed(generation, "dial timed out".into()));
                }
            }
        });
    }

    fn on_upstream(&mut self, event: UpEvent) {
        match event {
            UpEvent::Connected(generation, upstream) if generation == self.generation => {
                self.dialing = false;
                self.down_logged = false;
                self.log(format!(
                    "upstream connected on 127.0.0.1:{}",
                    self.shared.upstream
                ));
                if let Some(notification) = &self.ide_connected {
                    let _ = upstream.send(Message::text(notification.clone()));
                    self.log("ide_connected replayed to upstream");
                }
                for held in std::mem::take(&mut self.held) {
                    self.log(format!("request {} (initialize) relayed", held.id));
                    self.pending
                        .insert(held.id.to_string(), (held.id, "initialize".to_owned()));
                    let _ = upstream.send(Message::text(held.text));
                }
                self.upstream = Some((generation, upstream));
            }
            UpEvent::Failed(generation, err) if generation == self.generation => {
                self.dialing = false;
                if !self.down_logged {
                    self.down_logged = true;
                    self.log(format!(
                        "upstream 127.0.0.1:{} not reachable ({err}); redialing every {:.1} s",
                        self.shared.upstream,
                        self.shared.retry.as_secs_f64()
                    ));
                }
            }
            UpEvent::Text(generation, text) if self.is_current(generation) => {
                if let Ok(answer) = serde_json::from_str::<Value>(&text) {
                    if answer.get("method").is_none() {
                        if let Some(id) = answer.get("id") {
                            self.pending.remove(&id.to_string());
                        }
                    }
                }
                let _ = self.to_client.send(Message::text(text));
            }
            UpEvent::Lost(generation, reason) if self.is_current(generation) => {
                self.upstream = None;
                self.down_logged = true;
                self.log(format!("upstream lost ({reason})"));
                let in_flight: Vec<(Value, String)> =
                    self.pending.drain().map(|(_, entry)| entry).collect();
                for (id, method) in in_flight {
                    self.answer_not_connected(&id, &method);
                }
            }
            // Events of an upstream that is no longer the live one.
            _ => {}
        }
    }
}

async fn connect_upstream(shared: &Shared) -> Result<Upstream, String> {
    let mut request = format!("ws://127.0.0.1:{}", shared.upstream)
        .into_client_request()
        .map_err(|err| err.to_string())?;
    let headers = request.headers_mut();
    headers.insert(PROTOCOL_HEADER, HeaderValue::from_static(PROTOCOL));
    headers.insert(AUTH_HEADER, shared.token_header.clone());
    let (ws, _) = connect_async(request)
        .await
        .map_err(|err| err.to_string())?;
    Ok(ws)
}

/// Runs one upstream connection until it ends or the session drops it.
async fn run_upstream(generation: u64, ws: Upstream, events: mpsc::UnboundedSender<UpEvent>) {
    let (mut sink, mut stream) = ws.split();
    let (writer, mut outgoing) = mpsc::unbounded_channel::<Message>();
    if events.send(UpEvent::Connected(generation, writer)).is_err() {
        return;
    }
    let mut ping = time::interval_at(Instant::now() + PING_EVERY, PING_EVERY);
    let mut last_heard = Instant::now();
    let reason = loop {
        tokio::select! {
            message = outgoing.recv() => match message {
                Some(message) => {
                    if let Err(err) = sink.send(message).await {
                        break err.to_string();
                    }
                }
                // The session let this upstream go.
                None => {
                    let _ = sink.close().await;
                    return;
                }
            },
            incoming = stream.next() => match incoming {
                Some(Ok(Message::Text(text))) => {
                    last_heard = Instant::now();
                    if events.send(UpEvent::Text(generation, text.as_str().to_owned())).is_err() {
                        return;
                    }
                }
                Some(Ok(Message::Close(_))) | None => break "closed".to_owned(),
                Some(Err(err)) => break err.to_string(),
                Some(Ok(_)) => last_heard = Instant::now(),
            },
            _ = ping.tick() => {
                if last_heard.elapsed() > SILENCE_LIMIT {
                    break "no answer to ping".to_owned();
                }
                if let Err(err) = sink.send(Message::Ping(Default::default())).await {
                    break err.to_string();
                }
            }
        }
    };
    let _ = events.send(UpEvent::Lost(generation, reason));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn civil_dates() {
        assert_eq!(civil_from_days(0), (1970, 1, 1));
        assert_eq!(civil_from_days(20_453), (2025, 12, 31));
        assert_eq!(civil_from_days(11_016), (2000, 2, 29));
    }

    #[test]
    fn retry_defaults_and_parses() {
        let args = |list: &[&str]| parse_args(list.iter().map(|s| s.to_string()));
        let base = [
            "--listen",
            "1",
            "--upstream",
            "2",
            "--token-file",
            "t",
            "--parent",
            "3",
            "--log",
            "l",
        ];
        assert_eq!(args(&base).unwrap().retry, Duration::from_millis(1500));
        let mut with_retry = base.to_vec();
        with_retry.extend(["--retry", "0.25"]);
        assert_eq!(args(&with_retry).unwrap().retry, Duration::from_millis(250));
        assert!(args(&base[..8]).is_err());
    }
}
