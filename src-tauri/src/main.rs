#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod bridge;
mod migrate;
mod print;
mod server;
mod updater;

use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use tauri::{AppHandle, Manager};

pub const APP_PORT: u16 = 47839;

pub struct Shared {
    pub app: AppHandle,
    pub dist: PathBuf,
    pub data: PathBuf,
    pub token: String,
    pub quitting: Mutex<bool>,
}

static SHARED: OnceLock<Arc<Shared>> = OnceLock::new();
pub fn shared() -> &'static Arc<Shared> {
    SHARED.get().expect("shared not initialised")
}

pub fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.unminimize();
        let _ = w.show();
        let _ = w.set_focus();
        focus_webview(&w);
    }
}

// WKWebView only receives keyboard input while it is the window's first responder.
// wry 0.58 assigns that once at construction (and skips it entirely for windows
// created hidden/unfocused), and macOS can drop it again on later focus changes.
// Re-assert it whenever the window is shown or gains focus, or typing dies in the app.
#[cfg(target_os = "macos")]
fn focus_webview(win: &tauri::WebviewWindow) {
    let _ = win.with_webview(|pw| {
        let ptr = pw.inner();
        if ptr.is_null() {
            return;
        }
        unsafe {
            let wk: &objc2_web_kit::WKWebView = &*(ptr as *const objc2_web_kit::WKWebView);
            if let Some(window) = wk.window() {
                window.makeFirstResponder(Some(wk));
            }
        }
    });
}

#[cfg(not(target_os = "macos"))]
fn focus_webview(_win: &tauri::WebviewWindow) {}

fn dist_dir() -> PathBuf {
    let exe = std::env::current_exe().expect("exe path");
    let dir = exe.parent().unwrap().to_path_buf();
    let cands = [
        dir.join("dist"),
        dir.join("../Resources/dist"),
        dir.join("../lib/coptic-khmi/dist"),
    ];
    for c in cands.iter() {
        if c.join("index.html").exists() {
            return c.canonicalize().unwrap_or_else(|_| c.clone());
        }
    }
    if let Ok(p) = std::env::var("KHMI_DIST") {
        return PathBuf::from(p);
    }
    dir.join("dist")
}

fn base_ua() -> &'static str {
    if cfg!(target_os = "windows") {
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Coptic-Khmi/1.0 Chrome/130.0.0.0 Safari/537.36 Electron/33.4.11"
    } else if cfg!(target_os = "macos") {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15 Coptic-Khmi/1.0 Electron/33.4.11"
    } else {
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15 Coptic-Khmi/1.0 Electron/33.4.11"
    }
}

fn make_token() -> String {
    if let Ok(t) = std::env::var("KHMI_TEST_TOKEN") {
        return t;
    }
    use sha2::{Digest, Sha256};
    let seed = format!(
        "{:?}-{}-{:?}",
        std::time::SystemTime::now(),
        std::process::id(),
        std::thread::current().id()
    );
    let h = Sha256::digest(seed.as_bytes());
    h.iter().map(|b| format!("{:02x}", b)).collect()
}


/// In-process Bible read for the webview. The app normally fetches /bible/... from
/// the built-in local server, but WebView2/Chromium may refuse loopback HTTP when
/// the machine is offline; IPC keeps the bundled Bible fully available offline.
#[tauri::command]
fn khmi_bible_read(rel: String) -> Result<String, String> {
    let sh = shared();
    crate::server::bible_read_at(&sh.dist, &sh.data, &rel)
}

fn main() {
    #[cfg(target_os = "linux")]
    {
        // avoids blank windows with some GPU/driver combinations on WebKitGTK
        if std::env::var("WEBKIT_DISABLE_DMABUF_RENDERER").is_err() {
            std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1");
        }
    }
    let background_arg = std::env::args().any(|a| a == "--background");
    let builder = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _argv, _cwd| {
            // second launch (e.g. from a clicked notification's khmi-open: link)
            show_main(app);
            bridge::emit_open(&serde_json::json!({ "type": "notification" }));
        }))
        .plugin(tauri_plugin_notification::init())
        .invoke_handler(tauri::generate_handler![khmi_bible_read])
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            Some(vec!["--background"]),
        ));
    let app = builder
        .setup(move |app| {
            let handle = app.handle().clone();
            let data = app.path().app_data_dir().expect("app data dir");
            std::fs::create_dir_all(&data).ok();
            let sh = Arc::new(Shared {
                app: handle.clone(),
                dist: dist_dir(),
                data,
                token: make_token(),
                quitting: Mutex::new(false),
            });
            let _ = SHARED.set(sh.clone());
            #[cfg(target_os = "windows")]
            {
                bridge::register_windows_aumid();
                bridge::register_open_scheme();
            }
            // fixed port keeps the localhost origin (and localStorage) stable
            let srv = match server::bind() {
                Ok(s) => s,
                Err(_) => {
                    std::thread::sleep(std::time::Duration::from_millis(500));
                    match server::bind() {
                        Ok(s) => s,
                        Err(e) => {
                            eprintln!("Cannot start: local port {} is in use: {}", APP_PORT, e);
                            std::process::exit(1);
                        }
                    }
                }
            };
            server::serve(srv);
            bridge::init_background(background_arg);

            let seed = migrate::import_from_electron(&sh.data);
            if seed.is_some() {
                println!("[khmi] imported settings from the previous Electron install");
            }
            let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "x64" };
            let init = bridge::init_script(&sh.token, arch, seed.as_deref());
            let hidden = background_arg && bridge::background_enabled();
            let url: url::Url = format!("http://127.0.0.1:{}/", APP_PORT).parse().unwrap();
            let h2 = handle.clone();
            let builder = tauri::WebviewWindowBuilder::new(app, "main", tauri::WebviewUrl::External(url))
                .title("Coptic ⲭⲏⲙⲓ")
                .inner_size(1280.0, 900.0)
                .min_inner_size(420.0, 600.0)
                .background_color(tauri::window::Color(7, 2, 2, 255))
                .user_agent(base_ua())
                .initialization_script(&init)
                .visible(!hidden)
                .on_download(move |_wv, ev| bridge::on_download(&h2, ev));
            // Startup sound must play with the splash like the Android app:
            // allow media autoplay without a user gesture in the webview.
            #[cfg(windows)]
            let builder = builder
                .additional_browser_args("--autoplay-policy=no-user-gesture-required");
            let win = builder.build()?;
            #[cfg(target_os = "linux")]
            {
                use webkit2gtk::{SettingsExt, WebViewExt};
                let _ = win.with_webview(|pw| {
                    let wv = pw.inner();
                    if let Some(settings) = wv.settings() {
                        settings.set_media_playback_requires_user_gesture(false);
                    }
                });
            }
            #[cfg(target_os = "macos")]
            {
                let _ = win.with_webview(|pw| {
                    let ptr = pw.inner();
                    if ptr.is_null() {
                        return;
                    }
                    unsafe {
                        let wk: &objc2_web_kit::WKWebView =
                            &*(ptr as *const objc2_web_kit::WKWebView);
                        wk.configuration().setMediaTypesRequiringUserActionForPlayback(
                            objc2_web_kit::WKAudiovisualMediaTypes::None,
                        );
                    }
                });
            }
            bridge::attach_window(&win);
            #[cfg(target_os = "macos")]
            {
                // Native menu with the standard Edit items: without it macOS delivers no
                // key equivalents (Cmd+C/V/X/A) to the WKWebView input manager.
                let menu = tauri::menu::Menu::default(app.handle())?;
                app.set_menu(menu)?;
                if !hidden {
                    let _ = win.set_focus();
                    focus_webview(&win);
                }
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building app");
    app.run(|_app, _event| {
        #[cfg(target_os = "macos")]
        match _event {
            tauri::RunEvent::Reopen { .. } => show_main(_app),
            tauri::RunEvent::WindowEvent {
                label,
                event: tauri::WindowEvent::Focused(true),
                ..
            } => {
                if let Some(w) = _app.get_webview_window(&label) {
                    focus_webview(&w);
                }
            }
            _ => {}
        }
    });
}
