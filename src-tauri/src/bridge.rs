// Native bridge: background mode (tray, close-to-tray, login item, feed toaster),
// notification scheduler, download handling, JS bridge injected into the page.
use crate::server::{agent, json_resp};
use serde_json::{json, Value};
use std::collections::HashSet;
use std::fs;
use std::io::Read;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Manager};
use tauri_plugin_autostart::ManagerExt as AutoExt;
use tauri_plugin_notification::NotificationExt;
use tiny_http::Request;

const SHEET_ID: &str = "1kZKjF2KDsGT0HslGSenN-pDTzx4FpX0QDPqX0ZOnriY";
const POLL_MS: u64 = 10_000;
const MAX_CURSORS: usize = 200;
const GRACE_MS: f64 = 3.0 * 60.0 * 60.0 * 1000.0;
const MAX_ITEMS: usize = 500;
const MAX_SHOWN_IDS: usize = 50;
const TYPES: [&str; 7] = [
    "daily_word",
    "coptic_month_start",
    "gregorian_new_year",
    "retention",
    "learning_reminder",
    "update",
    "sheet_message",
];

struct Bg {
    settings_file: PathBuf,
    cursor_file: PathBuf,
    sched_file: PathBuf,
    settings: Mutex<Value>,
    cursors: Mutex<Vec<String>>,
    hw: Mutex<String>,
    primed: Mutex<bool>,
    deferred: Mutex<HashSet<String>>,
    failures: Mutex<u32>,
    items: Mutex<Vec<Value>>,
    shown: Mutex<Vec<String>>,
    started_at_login: bool,
}
static BG: OnceLock<Bg> = OnceLock::new();
fn bg() -> &'static Bg {
    BG.get().expect("bg")
}

fn now_ms() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as f64).unwrap_or(0.0)
}

pub fn background_enabled() -> bool {
    bg().settings.lock().unwrap()["backgroundMode"].as_bool().unwrap_or(false)
}
fn start_at_login() -> bool {
    bg().settings.lock().unwrap()["startAtLogin"].as_bool().unwrap_or(false)
}

fn write_settings(patch: Value) -> Value {
    let mut s = bg().settings.lock().unwrap();
    if let (Some(o), Some(p)) = (s.as_object_mut(), patch.as_object()) {
        for (k, v) in p {
            o.insert(k.clone(), v.clone());
        }
    }
    let _ = fs::write(&bg().settings_file, serde_json::to_string_pretty(&*s).unwrap_or_default());
    s.clone()
}

fn mark_cursor(id: &str) {
    let mut c = bg().cursors.lock().unwrap();
    if !c.iter().any(|x| x == id) {
        c.push(id.to_string());
    }
    while c.len() > MAX_CURSORS {
        c.remove(0);
    }
    let _ = fs::write(&bg().cursor_file, serde_json::to_string(&*c).unwrap_or_default());
}
fn has_cursor(id: &str) -> bool {
    bg().cursors.lock().unwrap().iter().any(|x| x == id)
}

pub fn init_background(background_arg: bool) {
    let data = crate::shared().data.clone();
    let settings_file = data.join("background-settings.json");
    let cursor_file = data.join("notification-cursors.json");
    let sched_file = data.join("notification-schedule.json");
    let mut settings = json!({ "backgroundMode": false, "startAtLogin": false });
    if let Ok(t) = fs::read_to_string(&settings_file) {
        if let Ok(Value::Object(o)) = serde_json::from_str::<Value>(&t) {
            for (k, v) in o {
                settings[k] = v;
            }
        }
    }
    let cursors: Vec<String> = fs::read_to_string(&cursor_file)
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or_default();
    let mut items: Vec<Value> = Vec::new();
    let mut shown: Vec<String> = Vec::new();
    if let Some(Value::Object(o)) = fs::read_to_string(&sched_file).ok().and_then(|t| serde_json::from_str::<Value>(&t).ok()) {
        if let Some(Value::Array(a)) = o.get("items") {
            items = a.iter().filter_map(validate_item).collect();
            items.sort_by(|a, b| a["fireAt"].as_f64().partial_cmp(&b["fireAt"].as_f64()).unwrap());
        }
        if let Some(Value::Array(a)) = o.get("shownIds") {
            shown = a.iter().filter_map(|s| s.as_str().filter(|s| s.len() <= 128).map(String::from)).collect();
            let n = shown.len();
            if n > MAX_SHOWN_IDS {
                shown = shown.split_off(n - MAX_SHOWN_IDS);
            }
        }
    }
    let enabled = settings["backgroundMode"].as_bool().unwrap_or(false);
    let _ = BG.set(Bg {
        settings_file,
        cursor_file,
        sched_file,
        settings: Mutex::new(settings),
        cursors: Mutex::new(cursors),
        hw: Mutex::new(String::new()),
        primed: Mutex::new(false),
        deferred: Mutex::new(HashSet::new()),
        failures: Mutex::new(0),
        items: Mutex::new(items),
        shown: Mutex::new(shown),
        started_at_login: background_arg && enabled,
    });
    apply_login_item();
    // feed poller
    std::thread::spawn(|| loop {
        if background_enabled() {
            poll_tick();
        }
        std::thread::sleep(Duration::from_millis(POLL_MS));
    });
    // schedule scanner (also catches items missed while asleep)
    std::thread::spawn(|| loop {
        scan_and_arm();
        std::thread::sleep(Duration::from_secs(3));
    });
}

fn apply_login_item() {
    let app = &crate::shared().app;
    let al = app.autolaunch();
    if start_at_login() {
        let _ = al.enable();
    } else {
        let _ = al.disable();
    }
}

// ---------- notifications ----------
fn validate_item(raw: &Value) -> Option<Value> {
    let o = raw.as_object()?;
    let id = o.get("id")?.as_str().filter(|s| !s.is_empty() && s.len() <= 128)?;
    let ty = o.get("type")?.as_str().filter(|t| TYPES.contains(t))?;
    let fire_at = o.get("fireAt")?.as_f64().filter(|f| f.is_finite())?;
    let title = o.get("title")?.as_str().filter(|s| s.chars().count() <= 120)?;
    let body = o.get("body")?.as_str().filter(|s| s.chars().count() <= 4000)?;
    let mut item = json!({ "id": id, "type": ty, "fireAt": fire_at, "title": title, "body": body });
    if let Some(e) = o.get("entryId").and_then(|e| e.as_str()).filter(|e| e.len() <= 64) {
        item["entryId"] = json!(e);
    }
    Some(item)
}

fn persist_sched() {
    let b = bg();
    let doc = json!({ "items": &*b.items.lock().unwrap(), "shownIds": &*b.shown.lock().unwrap() });
    let tmp = b.sched_file.with_extension("json.tmp");
    if fs::write(&tmp, doc.to_string()).is_ok() {
        let _ = fs::rename(&tmp, &b.sched_file);
    }
}

fn os_notify(title: &str, body: &str) -> bool {
    notify_clickable(title, body)
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

/// Windows: a toast with protocol activation. Clicking it launches the
/// `khmi-open:` URL scheme (registered to this exe), which the existing
/// single-instance plugin turns into show_main + emit_open on the live app.
#[cfg(windows)]
fn notify_clickable(title: &str, body: &str) -> bool {
    use windows::core::HSTRING;
    use windows::Data::Xml::Dom::XmlDocument;
    use windows::UI::Notifications::{ToastNotification, ToastNotificationManager};
    let xml = format!(
        r#"<toast launch="khmi-open:" activationType="protocol"><visual><binding template="ToastGeneric"><text>{}</text><text>{}</text></binding></visual></toast>"#,
        xml_escape(title),
        xml_escape(body)
    );
    let shown = (|| -> windows::core::Result<()> {
        let doc = XmlDocument::new()?;
        doc.LoadXml(&HSTRING::from(xml.as_str()))?;
        let toast = ToastNotification::CreateToastNotification(&doc)?;
        let notifier = ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(
            "com.khmi.copticdictionary.desktop",
        ))?;
        notifier.Show(&toast)?;
        Ok(())
    })();
    match shown {
        Ok(()) => true,
        Err(_) => crate::shared()
            .app
            .notification()
            .builder()
            .title(title)
            .body(body)
            .show()
            .is_ok(),
    }
}

/// Register the khmi-open: URL scheme so toast protocol activation reaches us.
#[cfg(windows)]
pub fn register_open_scheme() {
    let exe = std::env::current_exe().unwrap_or_default();
    let base = "HKCU\\Software\\Classes\\khmi-open";
    let _ = std::process::Command::new("reg")
        .args(["add", base, "/ve", "/d", "URL:khmi-open", "/f"])
        .output();
    let _ = std::process::Command::new("reg")
        .args(["add", base, "/v", "URL Protocol", "/d", "", "/f"])
        .output();
    let cmd = format!("\"{}\" \"%1\"", exe.display());
    let _ = std::process::Command::new("reg")
        .args(["add", &format!("{}\\shell\\open\\command", base), "/ve", "/d", &cmd, "/f"])
        .output();
}

/// Linux: notify-rust with a default action; clicking the notification body
/// focuses the app and emits the open event.
#[cfg(target_os = "linux")]
fn notify_clickable(title: &str, body: &str) -> bool {
    let t = title.to_string();
    let b = body.to_string();
    std::thread::spawn(move || {
        let handle = notify_rust::Notification::new()
            .summary(&t)
            .body(&b)
            .appname("Coptic Khmi")
            .default_action("open")
            .show();
        if let Ok(h) = handle {
            h.wait_for_action(|action| {
                if action == "open" || action == "default" {
                    crate::show_main(&crate::shared().app);
                    emit_open(&serde_json::json!({ "type": "notification" }));
                }
            });
        }
    });
    true
}

/// macOS: notifications delivered by the running app activate it when clicked
/// (default UNUserNotificationCenter behavior); no extra wiring needed.
#[cfg(target_os = "macos")]
fn notify_clickable(title: &str, body: &str) -> bool {
    crate::shared()
        .app
        .notification()
        .builder()
        .title(title)
        .body(body)
        .show()
        .is_ok()
}

fn scan_and_arm() {
    let now = now_ms();
    let mut due: Vec<Value> = Vec::new();
    {
        let mut items = bg().items.lock().unwrap();
        if items.is_empty() {
            return;
        }
        let mut remaining = Vec::new();
        for it in items.drain(..) {
            let late = now - it["fireAt"].as_f64().unwrap_or(f64::MAX);
            if late < 0.0 {
                remaining.push(it);
            } else if late <= GRACE_MS {
                due.push(it);
            }
        }
        *items = remaining;
    }
    if due.is_empty() {
        // still persist if stale items were dropped
    }
    for it in &due {
        os_notify(it["title"].as_str().unwrap_or(""), it["body"].as_str().unwrap_or(""));
    }
    persist_sched();
}

fn sync_schedule(raw: &Value) -> Value {
    let list: Vec<Value> = raw.as_array().cloned().unwrap_or_default().into_iter().take(MAX_ITEMS).collect();
    let total = list.len();
    let mut items: Vec<Value> = list.iter().filter_map(validate_item).collect();
    items.sort_by(|a, b| a["fireAt"].as_f64().partial_cmp(&b["fireAt"].as_f64()).unwrap());
    let n = items.len();
    *bg().items.lock().unwrap() = items;
    persist_sched();
    scan_and_arm();
    json!({ "accepted": n, "rejected": total - n })
}

fn show_once(raw: &Value) -> Value {
    let o = match raw.as_object() {
        Some(o) => o,
        None => return json!({ "shown": false, "reason": "invalid" }),
    };
    let id = o.get("id").and_then(|v| v.as_str()).filter(|s| !s.is_empty() && s.len() <= 128);
    let title = o.get("title").and_then(|v| v.as_str()).filter(|s| s.chars().count() <= 120);
    let body = o.get("body").and_then(|v| v.as_str()).filter(|s| s.chars().count() <= 4000);
    let (id, title, body) = match (id, title, body) {
        (Some(a), Some(b), Some(c)) => (a, b, c),
        _ => return json!({ "shown": false, "reason": "invalid" }),
    };
    {
        let mut shown = bg().shown.lock().unwrap();
        if shown.iter().any(|s| s == id) {
            return json!({ "shown": false, "reason": "duplicate" });
        }
        shown.push(id.to_string());
        let n = shown.len();
        if n > MAX_SHOWN_IDS {
            *shown = shown.split_off(n - MAX_SHOWN_IDS);
        }
    }
    persist_sched();
    os_notify(title, body);
    json!({ "shown": true })
}

// ---------- feed poller ----------
fn gviz_rows(text: &str) -> Vec<Value> {
    let start = match text.find('{') {
        Some(s) => s,
        None => return vec![],
    };
    let mut t = text[start..].trim_end().to_string();
    if t.ends_with(");") {
        t.truncate(t.len() - 2);
    } else if t.ends_with(')') {
        t.truncate(t.len() - 1);
    }
    serde_json::from_str::<Value>(&t)
        .ok()
        .and_then(|j| j["table"]["rows"].as_array().cloned())
        .unwrap_or_default()
}

fn cell(row: &Value, i: usize) -> Option<String> {
    let v = &row["c"][i]["v"];
    match v {
        Value::Null => None,
        Value::String(s) => Some(s.clone()),
        other => Some(other.to_string()),
    }
}

fn utf16_len(s: &str) -> usize {
    s.encode_utf16().count()
}
fn utf16_prefix(s: &str, n: usize) -> String {
    let u: Vec<u16> = s.encode_utf16().take(n).collect();
    String::from_utf16_lossy(&u)
}

fn legacy_messages(rows: &[Value], hw: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for i in (1..rows.len()).rev() {
        let r = &rows[i];
        if !r["c"].is_array() {
            continue;
        }
        let row_hw = cell(r, 1).unwrap_or_default();
        let individual = cell(r, 4).map(|s| s.trim().to_string()).unwrap_or_default();
        let broadcast = cell(r, 5).map(|s| s.trim().to_string()).unwrap_or_default();
        let msg = if !broadcast.is_empty() && broadcast != "null" {
            broadcast
        } else if !hw.is_empty() && row_hw == hw && !individual.is_empty() && individual != "null" {
            individual
        } else {
            String::new()
        };
        if msg.is_empty() {
            continue;
        }
        out.push((format!("legacy_{}_{}", utf16_len(&msg), utf16_prefix(&msg, 20)), msg));
    }
    out
}

enum Presented {
    Yes,
    Deferred,
    No,
}

fn window_visible(app: &AppHandle) -> bool {
    app.get_webview_window("main").map(|w| w.is_visible().unwrap_or(false)).unwrap_or(false)
}

fn maybe_toast(body: &str) -> Presented {
    let app = &crate::shared().app;
    if window_visible(app) {
        *bg().failures.lock().unwrap() = 0;
        return Presented::Deferred;
    }
    if *bg().failures.lock().unwrap() >= 3 {
        return Presented::No;
    }
    if os_notify("ⲭⲏⲙⲓ", body) {
        *bg().failures.lock().unwrap() = 0;
        Presented::Yes
    } else {
        *bg().failures.lock().unwrap() += 1;
        Presented::No
    }
}

fn poll_tick() {
    let url = std::env::var("KHMI_LEGACY_FEED_URL").unwrap_or_else(|_| {
        format!(
            "https://docs.google.com/spreadsheets/d/{}/gviz/tq?tqx=out:json&sheet=KHMI_NOFICATION&range=A:F&headers=0",
            SHEET_ID
        )
    });
    let text = match agent().get(&url).call().ok().and_then(|r| r.into_string().ok()) {
        Some(t) => t,
        None => return,
    };
    let hw = bg().hw.lock().unwrap().clone();
    let msgs = legacy_messages(&gviz_rows(&text), &hw);
    {
        let mut primed = bg().primed.lock().unwrap();
        if !*primed {
            *primed = true;
            for (id, _) in &msgs {
                mark_cursor(id);
            }
            return;
        }
    }
    for (id, body) in &msgs {
        if has_cursor(id) || bg().deferred.lock().unwrap().contains(id) {
            continue;
        }
        if !body.is_empty() {
            match maybe_toast(body) {
                Presented::Yes => mark_cursor(id),
                Presented::Deferred => {
                    bg().deferred.lock().unwrap().insert(id.clone());
                }
                Presented::No => {}
            }
        } else {
            mark_cursor(id);
        }
        break;
    }
}

// ---------- tray / window ----------
// Tray objects must be created/removed on the main thread (macOS aborts otherwise).
pub fn ensure_tray() {
    let app = crate::shared().app.clone();
    let a2 = app.clone();
    let _ = app.run_on_main_thread(move || ensure_tray_main(a2));
}

pub fn remove_tray() {
    let app = crate::shared().app.clone();
    let a2 = app.clone();
    let _ = app.run_on_main_thread(move || {
        let _ = a2.remove_tray_by_id("khmi");
    });
}

fn ensure_tray_main(app: AppHandle) {
    use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
    use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
    if !background_enabled() || app.tray_by_id("khmi").is_some() {
        return;
    }
    let build = || -> tauri::Result<()> {
        let open = MenuItem::with_id(&app, "open", "Open", true, None::<&str>)?;
        let sep = PredefinedMenuItem::separator(&app)?;
        let quit = MenuItem::with_id(&app, "quit", "Quit", true, None::<&str>)?;
        let menu = Menu::with_items(&app, &[&open, &sep, &quit])?;
        let mut b = TrayIconBuilder::with_id("khmi")
            .tooltip("Coptic ⲭⲏⲙⲓ")
            .menu(&menu)
            .show_menu_on_left_click(false)
            .on_menu_event(|app, ev| match ev.id.as_ref() {
                "open" => crate::show_main(app),
                "quit" => {
                    *crate::shared().quitting.lock().unwrap() = true;
                    app.exit(0);
                }
                _ => {}
            })
            .on_tray_icon_event(|tray, ev| {
                if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = ev {
                    crate::show_main(tray.app_handle());
                }
            });
        if let Some(icon) = app.default_window_icon() {
            b = b.icon(icon.clone());
        }
        b.build(&app)?;
        Ok(())
    };
    let _ = build();
}

pub fn attach_window(win: &tauri::WebviewWindow) {
    let w = win.clone();
    win.on_window_event(move |ev| {
        if let tauri::WindowEvent::CloseRequested { api, .. } = ev {
            let quitting = *crate::shared().quitting.lock().unwrap();
            if !quitting && background_enabled() {
                api.prevent_close();
                ensure_tray();
                let _ = w.hide();
            }
        }
    });
    if bg().started_at_login {
        ensure_tray();
    }
}

// ---------- downloads ----------
pub fn on_download(app: &AppHandle, ev: tauri::webview::DownloadEvent<'_>) -> bool {
    use tauri::webview::DownloadEvent;
    match ev {
        DownloadEvent::Requested { url, destination } => {
            let dir = app.path().download_dir().unwrap_or_else(|_| std::env::temp_dir());
            let _ = fs::create_dir_all(&dir);
            let mut fname = destination.file_name().and_then(|n| n.to_str()).unwrap_or("download").to_string();
            let q: Vec<(String, String)> = url.query_pairs().map(|(a, b)| (a.to_string(), b.to_string())).collect();
            if let (Some(p), Some(_)) = (q.iter().find(|(k, _)| k == "p"), q.iter().find(|(k, _)| k == "dl")) {
                let dec = crate::server::pct_decode(&p.1);
                if let Some(last) = dec.rsplit('/').next() {
                    if !last.is_empty() {
                        fname = last.to_string();
                    }
                }
            }
            let has_ext = std::path::Path::new(&fname).extension().is_some();
            if !has_ext || fname == "download" {
                let secs = now_ms() as u64 / 1000;
                fname = format!("Coptic-Khmi-{}", secs);
            }
            let p = std::path::Path::new(&fname);
            let ext = p.extension().and_then(|e| e.to_str()).map(|e| format!(".{}", e)).unwrap_or_default();
            let base = p.file_stem().and_then(|e| e.to_str()).unwrap_or("file").to_string();
            let mut target = dir.join(format!("{}{}", base, ext));
            let mut n = 1;
            while target.exists() {
                target = dir.join(format!("{} ({}){}", base, n, ext));
                n += 1;
            }
            *destination = target;
            true
        }
        DownloadEvent::Finished { path, success, .. } => {
            if success && std::env::var("NO_REVEAL").is_err() {
                if let Some(p) = path {
                    reveal(&p);
                }
            }
            true
        }
        _ => true,
    }
}

fn reveal(p: &std::path::Path) {
    use std::process::Command;
    #[cfg(target_os = "windows")]
    {
        let _ = Command::new("explorer").arg(format!("/select,{}", p.display())).spawn();
    }
    #[cfg(target_os = "macos")]
    {
        let _ = Command::new("open").arg("-R").arg(p).spawn();
    }
    #[cfg(target_os = "linux")]
    {
        if let Some(d) = p.parent() {
            let _ = Command::new("xdg-open").arg(d).spawn();
        }
    }
}

pub fn open_external(url: &str) {
    if !(url.starts_with("http://") || url.starts_with("https://") || url.starts_with("mailto:") || url.starts_with("tel:")) {
        return;
    }
    use std::process::Command;
    #[cfg(target_os = "windows")]
    {
        let _ = Command::new("rundll32").arg("url.dll,FileProtocolHandler").arg(url).spawn();
    }
    #[cfg(target_os = "macos")]
    {
        let _ = Command::new("open").arg(url).spawn();
    }
    #[cfg(target_os = "linux")]
    {
        let _ = Command::new("xdg-open").arg(url).spawn();
    }
}

#[cfg(target_os = "windows")]
pub fn register_windows_aumid() {
    // Toasts from an unpackaged exe need a registered AppUserModelID to display.
    let id = "com.khmi.copticdictionary.desktop";
    let key = format!("HKCU\\Software\\Classes\\AppUserModelId\\{}", id);
    let _ = std::process::Command::new("reg")
        .args(["add", &key, "/v", "DisplayName", "/d", "Coptic Khmi", "/f"])
        .output();
}

pub fn print_pdf(rq: &mut Request, q: &dyn Fn(&str) -> Option<String>) -> Result<tiny_http::Response<Box<dyn Read + Send>>, String> {
    let _ = (rq, q);
    Ok(json_resp(501, json!({ "error": "print not supported in this build yet" })))
}

// ---------- JS bridge ----------
pub fn init_script(token: &str, arch: &str, seed_json: Option<&str>) -> String {
    let seed = seed_json.unwrap_or("{}");
    format!(
        r#"(function(){{
if(location.origin!=='http://127.0.0.1:{port}')return;
try {{ var SEED = {seed}; for (var sk in SEED) {{ if (localStorage.getItem(sk) === null) localStorage.setItem(sk, SEED[sk]); }} }} catch (e) {{}}
var T='{token}';
function call(cmd,args){{return fetch('/__khmi/'+cmd,{{method:'POST',headers:{{'x-khmi-token':T,'content-type':'application/json'}},body:JSON.stringify(args===undefined?[]:args)}}).then(function(r){{return r.text().then(function(t){{var j=t?JSON.parse(t):null;if(!r.ok)throw new Error((j&&j.error)||('HTTP '+r.status));return j;}});}});}}
var listeners=[];
window.__khmiEmitOpen=function(p){{listeners.slice().forEach(function(f){{try{{f(p);}}catch(e){{}}}});}};
Object.defineProperty(window,'khmiUpdate',{{value:Object.freeze({{
downloadAndStage:function(u,s){{return call('update.downloadAndStage',[u,s]);}},
relaunch:function(r){{return call('update.relaunch',[r]);}},
confirmHealthy:function(){{return call('update.confirmHealthy',[]);}},
arch:'{arch}'}})}});
Object.defineProperty(window,'khmiBackground',{{value:Object.freeze({{
getSettings:function(){{return call('background.getSettings',[]);}},
setBackgroundMode:function(on){{return call('background.setBackgroundMode',[!!on]);}},
setStartAtLogin:function(on){{return call('background.setStartAtLogin',[!!on]);}},
registerHardwareId:function(id){{return call('background.registerHardwareId',[String(id||'')]);}},
getToastedLegacyIds:function(){{return call('background.getToastedLegacyIds',[]);}},
seedShownIds:function(ids){{return call('background.seedShownIds',[ids]);}}}})}});
Object.defineProperty(window,'khmiNotifications',{{value:Object.freeze({{
syncSchedule:function(items){{return call('notifications.syncSchedule',[items]);}},
showOnce:function(m){{return call('notifications.showOnce',[m]);}},
onOpen:function(cb){{listeners.push(cb);return function(){{var i=listeners.indexOf(cb);if(i>=0)listeners.splice(i,1);}};}}}})}});
// Google Drive direct downloads are streamed same-origin through the local proxy.
function rw(u){{try{{if(typeof u==='string'){{var m=u.match(/^https:\/\/drive\.google\.com\/uc\?(?:.*&)?id=([A-Za-z0-9_-]+)/);if(m&&/export=download/.test(u))return location.origin+'/gdrive/'+m[1];}}}}catch(e){{}}return u;}}
var of=window.fetch;window.fetch=function(i,o){{if(typeof i==='string')i=rw(i);else if(i&&i.url){{var n=rw(i.url);if(n!==i.url)i=new Request(n,i);}}return of.call(this,i,o);}};
var ox=XMLHttpRequest.prototype.open;XMLHttpRequest.prototype.open=function(m,u){{arguments[1]=rw(String(u));return ox.apply(this,arguments);}};
[HTMLMediaElement,HTMLSourceElement].forEach(function(C){{var d=Object.getOwnPropertyDescriptor(C.prototype,'src');if(d&&d.set)Object.defineProperty(C.prototype,'src',{{get:d.get,set:function(v){{d.set.call(this,rw(v));}},configurable:true,enumerable:d.enumerable}});}});
var sa=Element.prototype.setAttribute;Element.prototype.setAttribute=function(k,v){{if(k==='src'&&typeof v==='string')v=rw(v);return sa.call(this,k,v);}};
// external links open in the system browser (same as the Electron host)
window.open=function(u){{if(u)call('shell.open',[String(u)]).catch(function(){{}});return null;}};
document.addEventListener('click',function(e){{var a=e.target&&e.target.closest&&e.target.closest('a[target=_blank]');if(a&&/^(https?:|mailto:|tel:)/.test(a.href)){{e.preventDefault();call('shell.open',[a.href]).catch(function(){{}});}}}},true);
}})();"#,
        port = crate::APP_PORT,
        seed = seed,
        token = token,
        arch = arch
    )
}

pub fn emit_open(payload: &Value) {
    if let Some(w) = crate::shared().app.get_webview_window("main") {
        let _ = w.eval(&format!("window.__khmiEmitOpen&&window.__khmiEmitOpen({})", payload));
    }
}

// ---------- /__khmi/* ----------
pub fn handle(rq: &mut Request, url_s: &str) -> tiny_http::Response<Box<dyn Read + Send>> {
    let tok = rq
        .headers()
        .iter()
        .find(|h| h.field.as_str().as_str().eq_ignore_ascii_case("x-khmi-token"))
        .map(|h| h.value.as_str().to_string())
        .unwrap_or_default();
    if tok != crate::shared().token {
        return json_resp(403, json!({ "error": "forbidden" }));
    }
    let cmd = url_s.trim_start_matches("/__khmi/").split('?').next().unwrap_or("").to_string();
    let mut body = Vec::new();
    let _ = rq.as_reader().read_to_end(&mut body);
    let args: Vec<Value> = serde_json::from_slice::<Value>(&body)
        .ok()
        .and_then(|v| v.as_array().cloned())
        .unwrap_or_default();
    let a0 = args.get(0).cloned().unwrap_or(Value::Null);
    let a1 = args.get(1).cloned().unwrap_or(Value::Null);
    let out: Result<Value, String> = match cmd.as_str() {
        "update.downloadAndStage" => crate::updater::download_and_stage(&a0, &a1),
        "update.relaunch" => crate::updater::relaunch(&a0).map(|_| Value::Null),
        "update.confirmHealthy" => {
            crate::updater::cleanup_stale_backup();
            Ok(Value::Null)
        }
        "background.getSettings" => Ok(bg().settings.lock().unwrap().clone()),
        "background.setBackgroundMode" => {
            let enable = a0.as_bool().unwrap_or(false);
            let s = write_settings(if enable {
                json!({ "backgroundMode": true })
            } else {
                json!({ "backgroundMode": false, "startAtLogin": false })
            });
            apply_login_item();
            if enable {
                ensure_tray();
            } else {
                remove_tray();
            }
            Ok(s)
        }
        "background.setStartAtLogin" => {
            let s = write_settings(json!({ "startAtLogin": a0.as_bool().unwrap_or(false) }));
            apply_login_item();
            Ok(s)
        }
        "background.registerHardwareId" => {
            *bg().hw.lock().unwrap() = a0.as_str().unwrap_or("").to_string();
            Ok(json!(true))
        }
        "background.seedShownIds" => match a0.as_array() {
            Some(a) => {
                let n = a.len();
                for id in a.iter().skip(n.saturating_sub(60)) {
                    if let Some(s) = id.as_str().and_then(|s| s.strip_prefix("msg_")) {
                        mark_cursor(&format!("legacy_{}", s));
                    }
                }
                Ok(json!(true))
            }
            None => Ok(json!(false)),
        },
        "background.getToastedLegacyIds" => {
            let ids: Vec<String> = bg()
                .cursors
                .lock()
                .unwrap()
                .iter()
                .filter_map(|id| id.strip_prefix("legacy_").map(|s| format!("msg_{}", s)))
                .collect();
            Ok(json!(ids))
        }
        "notifications.syncSchedule" => Ok(sync_schedule(&a0)),
        "notifications.showOnce" => Ok(show_once(&a0)),
        "shell.open" => {
            open_external(a0.as_str().unwrap_or(""));
            Ok(Value::Null)
        }
        _ => Err("unknown command".into()),
    };
    match out {
        Ok(v) => json_resp(200, v),
        Err(e) => json_resp(500, json!({ "error": e })),
    }
}
