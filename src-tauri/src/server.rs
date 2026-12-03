// Local HTTP server: static app, /__fs, /gdrive proxy, /bible, /__khmi bridge.
// Mirrors electron/main.js endpoint for endpoint.
use crate::{shared, APP_PORT};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use tiny_http::{Header, Method, Request, Response, Server, StatusCode};

type Resp = Response<Box<dyn Read + Send>>;

pub fn bind() -> Result<Server, String> {
    Server::http(format!("127.0.0.1:{}", APP_PORT)).map_err(|e| e.to_string())
}

pub fn serve(srv: Server) {
    std::thread::spawn(move || {
        for rq in srv.incoming_requests() {
            std::thread::spawn(move || handle(rq));
        }
    });
}

fn mime(path: &str) -> &'static str {
    let ext = Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| e.to_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "html" => "text/html",
        "js" => "text/javascript",
        "json" => "application/json",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "svg" => "image/svg+xml",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "wav" => "audio/wav",
        "mp3" => "audio/mpeg",
        "ogg" => "audio/ogg",
        "ico" => "image/x-icon",
        "wasm" => "application/wasm",
        "mp4" => "video/mp4",
        "pdf" => "application/pdf",
        "m4a" => "audio/mp4",
        "css" => "text/css",
        _ => "application/octet-stream",
    }
}

fn hdr(k: &str, v: &str) -> Header {
    Header::from_bytes(k.as_bytes(), v.as_bytes()).unwrap()
}

pub fn reader_resp(code: u16, headers: Vec<Header>, r: Box<dyn Read + Send>, len: Option<usize>) -> Resp {
    Response::new(StatusCode(code), headers, r, len, None)
}

pub fn bytes_resp(code: u16, ctype: &str, body: Vec<u8>) -> Resp {
    let n = body.len();
    reader_resp(code, vec![hdr("Content-Type", ctype)], Box::new(std::io::Cursor::new(body)), Some(n))
}

pub fn json_resp(code: u16, v: Value) -> Resp {
    bytes_resp(code, "application/json", v.to_string().into_bytes())
}

fn empty(code: u16) -> Resp {
    bytes_resp(code, "text/plain", Vec::new())
}

fn header_val(rq: &Request, name: &str) -> Option<String> {
    rq.headers()
        .iter()
        .find(|h| h.field.as_str().as_str().eq_ignore_ascii_case(name))
        .map(|h| h.value.as_str().to_string())
}

fn handle(mut rq: Request) {
    let url_s = rq.url().to_string();
    let method = rq.method().clone();
    let resp: Resp = if url_s.starts_with("/__fs/") {
        handle_fs(&mut rq, &url_s)
    } else if url_s.starts_with("/__khmi/") {
        crate::bridge::handle(&mut rq, &url_s)
    } else if url_s.starts_with("/audio/") {
        proxy_audio(&url_s, header_val(&rq, "range"))
    } else if let Some(id) = gdrive_id(&url_s) {
        proxy_drive(&id, header_val(&rq, "range"))
    } else {
        let p = pct_decode(url_s.split('?').next().unwrap_or("/"));
        if p.starts_with("/bible/") {
            serve_bible(&p)
        } else if method == Method::Get || method == Method::Head {
            serve_static(&p)
        } else {
            empty(405)
        }
    };
    let _ = rq.respond(resp);
}

fn gdrive_id(u: &str) -> Option<String> {
    let rest = u.strip_prefix("/gdrive/")?;
    let id: String = rest
        .chars()
        .take_while(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    if id.is_empty() {
        None
    } else {
        Some(id)
    }
}

pub fn pct_decode(s: &str) -> String {
    percent_encoding::percent_decode_str(s).decode_utf8_lossy().to_string()
}

fn clean_join(root: &Path, rel: &str) -> Option<PathBuf> {
    let mut out = root.to_path_buf();
    for comp in rel.split(|c| c == '/' || c == '\\') {
        match comp {
            "" | "." => {}
            ".." => return None,
            c => {
                if c.contains(':') {
                    return None;
                }
                out.push(c)
            }
        }
    }
    Some(out)
}

// ---------------- Embedded app pack (single-file distribution) ----------------
// The whole web UI and the Bible pack are compiled into the binary by
// scripts/pack-dist.js, so the shipped zip holds only the executable.
// Disk files stay as a dev fallback when the embedded map misses.
static APP_PACK: &[u8] = include_bytes!("../app.pack.br");
static BIBLE_PACK: &[u8] = include_bytes!("../bible.pack.br");

fn app_files() -> &'static HashMap<String, &'static [u8]> {
    static ONCE: OnceLock<HashMap<String, &'static [u8]>> = OnceLock::new();
    ONCE.get_or_init(|| unpack_app(APP_PACK).unwrap_or_default())
}

fn unpack_app(pack: &[u8]) -> Option<HashMap<String, &'static [u8]>> {
    let mut dec = brotli::Decompressor::new(pack, 65536);
    let mut buf = Vec::new();
    dec.read_to_end(&mut buf).ok()?;
    let raw: &'static [u8] = Box::leak(buf.into_boxed_slice());
    if raw.len() < 12 || &raw[..8] != b"KHMIPACK" {
        return None;
    }
    let count = u32::from_le_bytes(raw[8..12].try_into().ok()?) as usize;
    let mut map = HashMap::with_capacity(count);
    let mut i = 12usize;
    for _ in 0..count {
        if i + 6 > raw.len() {
            return None;
        }
        let nl = u16::from_le_bytes(raw[i..i + 2].try_into().ok()?) as usize;
        let sl = u32::from_le_bytes(raw[i + 2..i + 6].try_into().ok()?) as usize;
        i += 6;
        if i + nl + sl > raw.len() {
            return None;
        }
        let name = std::str::from_utf8(&raw[i..i + nl]).ok()?.to_string();
        i += nl;
        map.insert(name, &raw[i..i + sl]);
        i += sl;
    }
    Some(map)
}

fn serve_static(p: &str) -> Resp {
    let key = p.trim_start_matches('/');
    let files = app_files();
    if !files.is_empty() {
        let (name, body) = match files.get(key) {
            Some(b) => (key, *b),
            None => match files.get("index.html") {
                Some(b) => ("index.html", *b),
                None => return empty(404),
            },
        };
        return reader_resp(
            200,
            vec![hdr("Content-Type", mime(name))],
            Box::new(std::io::Cursor::new(body)),
            Some(body.len()),
        );
    }
    let root = &shared().dist;
    let mut f = match clean_join(root, p) {
        Some(f) => f,
        None => return empty(403),
    };
    if !f.exists() || f.is_dir() {
        f = root.join("index.html");
    }
    match fs::File::open(&f) {
        Ok(file) => {
            let len = file.metadata().map(|m| m.len() as usize).ok();
            reader_resp(200, vec![hdr("Content-Type", mime(f.to_str().unwrap_or("")))], Box::new(file), len)
        }
        Err(_) => empty(404),
    }
}

// ---------------- Bible pack ----------------
static BIBLE_LOCK: Mutex<()> = Mutex::new(());
const BIBLE_MARK: &str = ".unpacked";

pub fn bible_dir() -> PathBuf {
    shared().data.join("bible")
}

fn ensure_bible() -> Result<PathBuf, String> {
    ensure_bible_at(&shared().dist, &shared().data)
}

pub fn ensure_bible_at(dist: &Path, data: &Path) -> Result<PathBuf, String> {
    let _g = BIBLE_LOCK.lock().unwrap();
    let dir = data.join("bible");
    if dir.join(BIBLE_MARK).exists() {
        return Ok(dir);
    }
    // Prefer the compiled-in pack (single-file build); the loose file is the
    // dev/legacy fallback.
    let buf = if !BIBLE_PACK.is_empty() {
        let mut dec = brotli::Decompressor::new(BIBLE_PACK, 65536);
        let mut b = Vec::new();
        dec.read_to_end(&mut b).map_err(|e| e.to_string())?;
        b
    } else {
        let pack = dist.join("bible.pack.br");
        let f = fs::File::open(&pack).map_err(|e| format!("no Bible pack: {}", e))?;
        let mut dec = brotli::Decompressor::new(f, 65536);
        let mut b = Vec::new();
        dec.read_to_end(&mut b).map_err(|e| e.to_string())?;
        b
    };
    let files: serde_json::Map<String, Value> = serde_json::from_slice(&buf).map_err(|e| e.to_string())?;
    let tmp = data.join(format!("bible.tmp-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    let mut n = 0;
    for (rel, v) in files.iter() {
        let s = match v.as_str() {
            Some(s) => s,
            None => continue,
        };
        let target = match clean_join(&tmp, rel) {
            Some(t) => t,
            None => continue,
        };
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        fs::write(&target, s).map_err(|e| e.to_string())?;
        n += 1;
    }
    fs::write(tmp.join(BIBLE_MARK), n.to_string()).map_err(|e| e.to_string())?;
    let _ = fs::remove_dir_all(&dir);
    fs::rename(&tmp, &dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

/// Read one unpacked Bible JSON file. Used by the in-process IPC command so the
/// Bible keeps working with no network: WebView2/Chromium can refuse even
/// loopback HTTP when the system reports offline.
pub fn bible_read_at(dist: &Path, data: &Path, rel: &str) -> Result<String, String> {
    let dir = ensure_bible_at(dist, data)?;
    let f = match clean_join(&dir, rel) {
        Some(f) => f,
        None => return Err("bad path".to_string()),
    };
    fs::read_to_string(&f).map_err(|e| format!("bible read {}: {}", rel, e))
}

fn serve_bible(p: &str) -> Resp {
    let dir = match ensure_bible() {
        Ok(d) => d,
        Err(_) => return empty(503),
    };
    let f = match clean_join(&dir, &p["/bible/".len()..]) {
        Some(f) => f,
        None => return empty(404),
    };
    match fs::File::open(&f) {
        Ok(file) => {
            let len = file.metadata().map(|m| m.len() as usize).ok();
            reader_resp(200, vec![hdr("Content-Type", "application/json")], Box::new(file), len)
        }
        Err(_) => empty(404),
    }
}

// ---------------- Google Drive proxy ----------------
pub fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .redirects(8)
        .user_agent("Mozilla/5.0")
        .timeout_connect(std::time::Duration::from_secs(20))
        .build()
}

fn proxy_drive(id: &str, range: Option<String>) -> Resp {
    let url = format!("https://drive.usercontent.google.com/download?id={}&export=download&confirm=t", id);
    let mut req = agent().get(&url);
    if let Some(r) = range {
        req = req.set("Range", &r);
    }
    let up = match req.call() {
        Ok(r) => r,
        Err(ureq::Error::Status(_, r)) => r,
        Err(_) => return empty(502),
    };
    let status = up.status();
    let mut h = vec![hdr("Accept-Ranges", "bytes")];
    let ct = up.header("content-type").unwrap_or("").to_string();
    h.push(hdr("Content-Type", if ct.starts_with("audio/") { &ct } else { "video/mp4" }));
    let len = up.header("content-length").and_then(|v| v.parse::<usize>().ok());
    if let Some(cr) = up.header("content-range") {
        h.push(hdr("Content-Range", cr));
    }
    reader_resp(status, h, up.into_reader(), len)
}

// Chromium rejects GitHub raw audio responses whose Content-Disposition filename
// contains a comma (parsed as two headers -> ERR_RESPONSE_HEADERS_MULTIPLE_CONTENT_DISPOSITION),
// which would stall the 15,022-file audio download on WebView2 forever. Proxying the
// fixed audio prefix through the local server avoids Chromium's header parsing entirely.
fn proxy_audio(uri: &str, range: Option<String>) -> Resp {
    let tail = match uri.strip_prefix("/audio/") {
        Some(t) if !t.is_empty() && !t.split('/').any(|seg| seg == "..") => t,
        _ => return empty(400),
    };
    let url = format!(
        "https://raw.githubusercontent.com/abr429701-oss/coptic-dictionary-bot/audio/{}",
        tail.split('?').next().unwrap_or("")
    );
    let mut req = agent().get(&url);
    if let Some(r) = range {
        req = req.set("Range", &r);
    }
    let up = match req.call() {
        Ok(r) => r,
        Err(ureq::Error::Status(_, r)) => r,
        Err(_) => return empty(502),
    };
    let status = up.status();
    let mut h = vec![hdr("Accept-Ranges", "bytes")];
    let ct = up.header("content-type").unwrap_or("").to_string();
    h.push(hdr("Content-Type", if ct.starts_with("audio/") { &ct } else { "audio/ogg" }));
    let len = up.header("content-length").and_then(|v| v.parse::<usize>().ok());
    if let Some(cr) = up.header("content-range") {
        h.push(hdr("Content-Range", cr));
    }
    reader_resp(status, h, up.into_reader(), len)
}

// ---------------- /__fs ----------------
struct Prog {
    written: u64,
    total: u64,
    cancel: Arc<AtomicBool>,
}
static PROGRESS: OnceLock<Mutex<HashMap<String, Prog>>> = OnceLock::new();
fn progress() -> &'static Mutex<HashMap<String, Prog>> {
    PROGRESS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn roots() -> (PathBuf, PathBuf) {
    let d = shared().data.join("docs");
    let c = shared().data.join("cache");
    let _ = fs::create_dir_all(&d);
    let _ = fs::create_dir_all(&c);
    (d, c)
}

pub(crate) fn real_path(uri: &str) -> Result<PathBuf, String> {
    let p = pct_decode(uri);
    let rest = p.strip_prefix("file:///").ok_or("bad path")?;
    let (kind, tail) = match rest.split_once('/') {
        Some((k, t)) => (k, t),
        None => (rest, ""),
    };
    let (docs, cache) = roots();
    let root = match kind {
        "docs" => docs,
        "cache" => cache,
        _ => return Err("bad path".into()),
    };
    clean_join(&root, tail).ok_or_else(|| "bad path".to_string())
}

fn dl_url(u: &str) -> String {
    if let Some(rest) = u.strip_prefix("https://drive.google.com/uc?") {
        for kv in rest.split('&') {
            if let Some(id) = kv.strip_prefix("id=") {
                if !id.is_empty() && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') {
                    return format!("https://drive.usercontent.google.com/download?id={}&export=download&confirm=t", id);
                }
            }
        }
    }
    u.to_string()
}

fn handle_fs(rq: &mut Request, url_s: &str) -> Resp {
    let u = match url::Url::parse(&format!("http://x{}", url_s)) {
        Ok(u) => u,
        Err(_) => return empty(400),
    };
    let q = |k: &str| -> Option<String> { u.query_pairs().find(|(a, _)| a == k).map(|(_, v)| v.to_string()) };
    let op = u.path().trim_start_matches("/__fs/").to_string();
    match fs_op(rq, &op, &q) {
        Ok(r) => r,
        Err(e) => json_resp(500, json!({ "error": e })),
    }
}

fn fs_op(rq: &mut Request, op: &str, q: &dyn Fn(&str) -> Option<String>) -> Result<Resp, String> {
    let e = |x: std::io::Error| x.to_string();
    match op {
        "file" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            if !f.exists() {
                return Ok(empty(404));
            }
            let size = fs::metadata(&f).map_err(e)?.len();
            let ctype = mime(f.to_str().unwrap_or(""));
            let range = header_val(rq, "range").and_then(|r| {
                let r = r.strip_prefix("bytes=")?.to_string();
                let (a, b) = r.split_once('-')?;
                Some((a.to_string(), b.to_string()))
            });
            let mut file = fs::File::open(&f).map_err(e)?;
            if let Some((a, b)) = range {
                let a: u64 = a.parse().unwrap_or(0);
                let b: u64 = b.parse().unwrap_or(size.saturating_sub(1));
                file.seek(SeekFrom::Start(a)).map_err(e)?;
                let n = b + 1 - a;
                return Ok(reader_resp(
                    206,
                    vec![
                        hdr("Content-Type", ctype),
                        hdr("Accept-Ranges", "bytes"),
                        hdr("Content-Range", &format!("bytes {}-{}/{}", a, b, size)),
                    ],
                    Box::new(file.take(n)),
                    Some(n as usize),
                ));
            }
            let mut h = vec![hdr("Content-Type", ctype), hdr("Accept-Ranges", "bytes")];
            if q("dl").is_some() {
                let name = f.file_name().and_then(|n| n.to_str()).unwrap_or("file");
                let enc: String = percent_encoding::utf8_percent_encode(name, percent_encoding::NON_ALPHANUMERIC).to_string();
                h.push(hdr("Content-Disposition", &format!("attachment; filename*=UTF-8''{}", enc)));
            }
            Ok(reader_resp(200, h, Box::new(file), Some(size as usize)))
        }
        "info" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            match fs::metadata(&f) {
                Err(_) => Ok(json_resp(200, json!({ "exists": false }))),
                Ok(m) => {
                    let mt = m
                        .modified()
                        .ok()
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_secs_f64())
                        .unwrap_or(0.0);
                    Ok(json_resp(
                        200,
                        json!({ "exists": true, "isDirectory": m.is_dir(), "size": m.len(), "modificationTime": mt }),
                    ))
                }
            }
        }
        "print" => crate::print::print_pdf(rq, q),
        "print-render" => Ok(crate::print::render_response()),
        "mkdir" => {
            fs::create_dir_all(real_path(&q("p").unwrap_or_default())?).map_err(e)?;
            Ok(json_resp(200, json!({ "ok": true })))
        }
        "delete" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            if f.is_dir() {
                let _ = fs::remove_dir_all(&f);
            } else {
                let _ = fs::remove_file(&f);
            }
            Ok(json_resp(200, json!({ "ok": true })))
        }
        "ls" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            let mut names: Vec<String> = Vec::new();
            if f.exists() {
                for ent in fs::read_dir(&f).map_err(e)? {
                    names.push(ent.map_err(e)?.file_name().to_string_lossy().to_string());
                }
            }
            Ok(json_resp(200, json!(names)))
        }
        "move" | "copy" => {
            let a = real_path(&q("from").unwrap_or_default())?;
            let b = real_path(&q("to").unwrap_or_default())?;
            if let Some(p) = b.parent() {
                fs::create_dir_all(p).map_err(e)?;
            }
            if op == "move" {
                if fs::rename(&a, &b).is_err() {
                    fs::copy(&a, &b).map_err(e)?;
                    let _ = fs::remove_file(&a);
                }
            } else {
                fs::copy(&a, &b).map_err(e)?;
            }
            Ok(json_resp(200, json!({ "ok": true })))
        }
        "write" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            if let Some(p) = f.parent() {
                fs::create_dir_all(p).map_err(e)?;
            }
            let mut body = Vec::new();
            rq.as_reader().read_to_end(&mut body).map_err(e)?;
            if q("enc").as_deref() == Some("base64") {
                let s = String::from_utf8_lossy(&body).to_string();
                body = b64_decode(&s);
            }
            fs::write(&f, body).map_err(e)?;
            Ok(json_resp(200, json!({ "ok": true })))
        }
        "read" => {
            let f = real_path(&q("p").unwrap_or_default())?;
            let b = fs::read(&f).map_err(e)?;
            let out = if q("enc").as_deref() == Some("base64") {
                b64_encode(&b).into_bytes()
            } else {
                String::from_utf8_lossy(&b).to_string().into_bytes()
            };
            Ok(bytes_resp(200, "text/plain; charset=utf-8", out))
        }
        "download" => {
            let id = q("id").unwrap_or_else(|| {
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_millis().to_string())
                    .unwrap_or_default()
            });
            let dest = real_path(&q("p").unwrap_or_default())?;
            let resume = q("resume").as_deref() == Some("1") && dest.exists();
            let start = if resume { fs::metadata(&dest).map(|m| m.len()).unwrap_or(0) } else { 0 };
            let cancel = Arc::new(AtomicBool::new(false));
            progress().lock().unwrap().insert(id.clone(), Prog { written: 0, total: 0, cancel: cancel.clone() });
            let r = download_to(&dl_url(&q("url").unwrap_or_default()), &dest, &id, start, &cancel);
            progress().lock().unwrap().remove(&id);
            match r {
                Ok((status, written)) => Ok(json_resp(200, json!({ "status": status, "bytes": written }))),
                Err(er) => Ok(json_resp(500, json!({ "error": er }))),
            }
        }
        "progress" => {
            let id = q("id").unwrap_or_default();
            let g = progress().lock().unwrap();
            Ok(match g.get(&id) {
                Some(s) => json_resp(200, json!({ "written": s.written, "total": s.total })),
                None => json_resp(200, json!({ "done": true })),
            })
        }
        "cancel" => {
            let id = q("id").unwrap_or_default();
            if let Some(s) = progress().lock().unwrap().remove(&id) {
                s.cancel.store(true, Ordering::SeqCst);
            }
            Ok(json_resp(200, json!({ "ok": true })))
        }
        _ => Ok(empty(404)),
    }
}

fn download_to(url: &str, dest: &Path, id: &str, start: u64, cancel: &AtomicBool) -> Result<(u16, u64), String> {
    let mut req = agent().get(url);
    if start > 0 {
        req = req.set("Range", &format!("bytes={}-", start));
    }
    let up = match req.call() {
        Ok(r) => r,
        Err(ureq::Error::Status(c, _)) => return Err(format!("HTTP {}", c)),
        Err(er) => return Err(er.to_string()),
    };
    let status = up.status();
    if let Some(p) = dest.parent() {
        fs::create_dir_all(p).map_err(|x| x.to_string())?;
    }
    let partial = status == 206;
    let total = up.header("content-length").and_then(|v| v.parse::<u64>().ok()).unwrap_or(0) + if partial { start } else { 0 };
    let mut out = if partial {
        fs::OpenOptions::new().append(true).open(dest).map_err(|x| x.to_string())?
    } else {
        fs::File::create(dest).map_err(|x| x.to_string())?
    };
    let mut written = if partial { start } else { 0 };
    let mut rd = up.into_reader();
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        if cancel.load(Ordering::SeqCst) {
            return Err("aborted".into());
        }
        let n = rd.read(&mut buf).map_err(|x| x.to_string())?;
        if n == 0 {
            break;
        }
        out.write_all(&buf[..n]).map_err(|x| x.to_string())?;
        written += n as u64;
        if let Some(p) = progress().lock().unwrap().get_mut(id) {
            p.written = written;
            p.total = total;
        }
    }
    Ok((status, written))
}

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
pub fn b64_encode(b: &[u8]) -> String {
    let mut out = String::with_capacity(b.len() * 4 / 3 + 4);
    for ch in b.chunks(3) {
        let n = (ch[0] as u32) << 16 | (*ch.get(1).unwrap_or(&0) as u32) << 8 | *ch.get(2).unwrap_or(&0) as u32;
        out.push(B64[(n >> 18 & 63) as usize] as char);
        out.push(B64[(n >> 12 & 63) as usize] as char);
        out.push(if ch.len() > 1 { B64[(n >> 6 & 63) as usize] as char } else { '=' });
        out.push(if ch.len() > 2 { B64[(n & 63) as usize] as char } else { '=' });
    }
    out
}
pub fn b64_decode(s: &str) -> Vec<u8> {
    let mut out = Vec::new();
    let mut acc: u32 = 0;
    let mut bits = 0;
    for c in s.bytes() {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            _ => continue,
        } as u32;
        acc = acc << 6 | v;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((acc >> bits & 0xff) as u8);
        }
    }
    out
}

#[cfg(test)]
mod bible_tests {
    use super::*;
    use std::io::Write as _;

    #[test]
    fn bible_read_at_unpacks_and_reads_offline() {
        let root = std::env::temp_dir().join(format!("khmi-bible-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dist = root.join("dist");
        let data = root.join("data");
        fs::create_dir_all(&dist).unwrap();
        fs::create_dir_all(&data).unwrap();
        let payload = json!({
            "ar/99-Test.json": "[{\"chapter\":1,\"verse\":1,\"text\":\"test\"}]"
        });
        let mut enc = brotli::CompressorWriter::new(Vec::new(), 4096, 5, 22);
        enc.write_all(payload.to_string().as_bytes()).unwrap();
        let packed = enc.into_inner();
        fs::write(dist.join("bible.pack.br"), packed).unwrap();

        let text = bible_read_at(&dist, &data, "ar/99-Test.json").unwrap();
        assert!(text.contains("test"));
        // second call hits the unpacked marker path
        let text2 = bible_read_at(&dist, &data, "ar/99-Test.json").unwrap();
        assert_eq!(text, text2);
        // traversal is refused
        assert!(bible_read_at(&dist, &data, "../secret").is_err());
        let _ = fs::remove_dir_all(&root);
    }
}
