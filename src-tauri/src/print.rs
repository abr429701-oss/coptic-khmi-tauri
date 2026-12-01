//! Print-to-PDF export for the desktop shell (replaces Electron's webContents.printToPDF).
//!
//! The web app POSTs the chapter HTML to /__fs/print?p=file:///cache/<name>.pdf.
//! We serve that HTML once at /__fs/print-render (same origin, so fonts and
//! /__fs assets resolve), load it in a hidden window and ask the platform
//! webview to render it to a PDF file:
//!   Windows: WebView2 ICoreWebView2_7::PrintToPdf
//!   Linux:   WebKit2GTK PrintOperation with the "Print to File" printer
//!   macOS:   WKWebView createPDFWithConfiguration:completionHandler:

use serde_json::json;
use std::io::Read;
use std::path::PathBuf;
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Manager};

use crate::server::{bytes_resp, json_resp};

type Resp = tiny_http::Response<Box<dyn Read + Send>>;
type ResultTx = Arc<Mutex<Option<mpsc::Sender<Result<(), String>>>>>;

static PRINT_HTML: Mutex<Option<String>> = Mutex::new(None);

/// One-shot HTML for the hidden print window (see /__fs/print-render).
pub fn take_render_html() -> Option<String> {
    PRINT_HTML.lock().unwrap().take()
}

pub fn print_pdf(rq: &mut tiny_http::Request, q: &dyn Fn(&str) -> Option<String>) -> Result<Resp, String> {
    let out = crate::server::real_path(&q("p").unwrap_or_default())?;
    let mut body = Vec::new();
    rq.as_reader()
        .take(25 * 1024 * 1024)
        .read_to_end(&mut body)
        .map_err(|e| e.to_string())?;
    let html = String::from_utf8(body).map_err(|_| "html must be utf-8".to_string())?;
    if html.trim().is_empty() {
        return Err("empty html".into());
    }
    *PRINT_HTML.lock().unwrap() = Some(html);
    if let Some(parent) = out.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let _ = std::fs::remove_file(&out);

    let (tx, rx) = mpsc::channel::<Result<(), String>>();
    let app = crate::shared().app.clone();
    let out_c = out.clone();
    std::thread::spawn(move || {
        let app2 = app.clone();
        let _ = app.run_on_main_thread(move || {
            spawn_print_window(&app2, out_c, tx);
        });
    });
    match rx.recv_timeout(Duration::from_secs(90)) {
        Ok(Ok(())) => Ok(json_resp(200, json!({ "ok": true }))),
        Ok(Err(e)) => Err(e),
        Err(_) => Err("print timed out".into()),
    }
}

/// Serves the stored HTML to the hidden print window.
pub fn render_response() -> Resp {
    let html = take_render_html().unwrap_or_else(|| "<html><body></body></html>".to_string());
    bytes_resp(200, "text/html; charset=utf-8", html.into_bytes())
}

fn spawn_print_window(app: &AppHandle, out: PathBuf, tx: mpsc::Sender<Result<(), String>>) {
    let label = format!("print-{}", std::process::id());
    let url: url::Url = format!("http://127.0.0.1:{}/__fs/print-render", crate::APP_PORT)
        .parse()
        .unwrap();
    let tx: ResultTx = Arc::new(Mutex::new(Some(tx)));
    let tx_c = tx.clone();
    let out_c = out.clone();
    let app_c = app.clone();
    let label_c = label.clone();
    let builder = tauri::WebviewWindowBuilder::new(app, &label, tauri::WebviewUrl::External(url))
        .title("")
        .inner_size(794.0, 1123.0)
        .visible(false);
    // WebView2 rejects creating a second webview on the same user data folder
    // with different browser args (HRESULT 0x8007139F); match the main window.
    #[cfg(windows)]
    let builder = builder
        .additional_browser_args("--autoplay-policy=no-user-gesture-required");
    let r = builder
        .on_page_load(move |webview, payload| {
            if payload.event() != tauri::webview::PageLoadEvent::Finished {
                return;
            }
            let out = out_c.clone();
            let tx = tx_c.clone();
            let app2 = app_c.clone();
            let label2 = label_c.clone();
            std::thread::spawn(move || {
                // web fonts and images can land after the load event
                std::thread::sleep(Duration::from_millis(800));
                run_platform_print(webview, out, tx, app2, label2);
            });
        })
        .build();
    if let Err(e) = r {
        finish(app, &label, &tx, Err(e.to_string()));
    }
}

fn finish(app: &AppHandle, label: &str, tx: &ResultTx, res: Result<(), String>) {
    if let Some(w) = app.get_webview_window(label) {
        let _ = w.close();
    }
    if let Some(t) = tx.lock().unwrap().take() {
        let _ = t.send(res);
    }
}

fn is_pdf(path: &PathBuf) -> bool {
    std::fs::read(path)
        .map(|b| b.starts_with(b"%PDF"))
        .unwrap_or(false)
}

#[cfg(target_os = "linux")]
fn run_platform_print(
    webview: tauri::WebviewWindow,
    out: PathBuf,
    tx: ResultTx,
    app: AppHandle,
    label: String,
) {
    use webkit2gtk::{PrintOperation, PrintOperationExt};

    let out_uri = format!("file://{}", out.display());
    let r = webview.with_webview(move |pw| {
        let wv = pw.inner();
        let settings = gtk::PrintSettings::new();
        settings.set_printer("Print to File");
        settings.set("output-uri", Some(&out_uri));
        settings.set("output-file-format", Some("pdf"));
        let op = PrintOperation::new(&wv);
        op.set_print_settings(&settings);
        op.print();
    });
    if let Err(e) = r {
        finish(&app, &label, &tx, Err(format!("webview unavailable: {}", e)));
        return;
    }
    // webkit_print_operation_print has no finished signal in this trimmed
    // binding: poll the output file until its size is stable and it is a PDF.
    let deadline = Instant::now() + Duration::from_secs(60);
    let mut last: Option<u64> = None;
    let mut stable = 0u32;
    let ok = loop {
        if Instant::now() > deadline {
            break false;
        }
        std::thread::sleep(Duration::from_millis(300));
        match std::fs::metadata(&out) {
            Ok(m) if m.len() > 0 => {
                if Some(m.len()) == last {
                    stable += 1;
                    if stable >= 3 {
                        break is_pdf(&out);
                    }
                } else {
                    stable = 0;
                    last = Some(m.len());
                }
            }
            _ => {}
        }
    };
    finish(
        &app,
        &label,
        &tx,
        if ok { Ok(()) } else { Err("pdf was not written".into()) },
    );
}

#[cfg(windows)]
fn run_platform_print(
    webview: tauri::WebviewWindow,
    out: PathBuf,
    tx: ResultTx,
    app: AppHandle,
    label: String,
) {
    use webview2_com::Microsoft::Web::WebView2::Win32::{ICoreWebView2PrintSettings, ICoreWebView2_7};
    use webview2_com::PrintToPdfCompletedHandler;
    use windows::core::{Interface, HSTRING};

    let (ptx, prx) = mpsc::channel::<Result<(), String>>();
    let out_s = out.to_string_lossy().to_string();
    let r = webview.with_webview(move |pw| {
        let controller = pw.controller();
        let wv2 = match unsafe { controller.CoreWebView2() } {
            Ok(w) => w,
            Err(e) => {
                let _ = ptx.send(Err(format!("no webview2: {}", e)));
                return;
            }
        };
        let wv7 = match wv2.cast::<ICoreWebView2_7>() {
            Ok(w) => w,
            Err(e) => {
                let _ = ptx.send(Err(format!("webview2 too old for PrintToPdf: {}", e)));
                return;
            }
        };
        let path = HSTRING::from(out_s.as_str());
        let ptx2 = ptx.clone();
        let handler = PrintToPdfCompletedHandler::create(Box::new(move |result, ok| {
            let res = match result {
                Ok(()) if ok => Ok(()),
                Ok(()) => Err("PrintToPdf reported failure".to_string()),
                Err(e) => Err(format!("PrintToPdf error: {}", e)),
            };
            let _ = ptx2.send(res);
            Ok(())
        }));
        if let Err(e) = unsafe { wv7.PrintToPdf(&path, None::<&ICoreWebView2PrintSettings>, &handler) } {
            let _ = ptx.send(Err(format!("PrintToPdf call failed: {}", e)));
        }
    });
    if let Err(e) = r {
        finish(&app, &label, &tx, Err(format!("webview unavailable: {}", e)));
        return;
    }
    let res = match prx.recv_timeout(Duration::from_secs(60)) {
        Ok(r) => r.and_then(|_| {
            if is_pdf(&out) {
                Ok(())
            } else {
                Err("pdf was not written".into())
            }
        }),
        Err(_) => Err("PrintToPdf timed out".into()),
    };
    finish(&app, &label, &tx, res);
}

#[cfg(target_os = "macos")]
fn run_platform_print(
    webview: tauri::WebviewWindow,
    out: PathBuf,
    tx: ResultTx,
    app: AppHandle,
    label: String,
) {
    use objc2_foundation::NSData;

    let (ptx, prx) = mpsc::channel::<Result<(), String>>();
    let out_c = out.clone();
    let r = webview.with_webview(move |pw| {
        let ptr = pw.inner();
        if ptr.is_null() {
            let _ = ptx.send(Err("no WKWebView handle".into()));
            return;
        }
        unsafe {
            let wk: &objc2_web_kit::WKWebView = &*(ptr as *const objc2_web_kit::WKWebView);
            let out_c2 = out_c.clone();
            let block = block2::RcBlock::new(move |data: *mut NSData, _err: *mut objc2_foundation::NSError| {
                let res = if !data.is_null() {
                    std::fs::write(&out_c2, (&*data).to_vec()).map_err(|e| e.to_string())
                } else {
                    Err("createPDF returned no data".to_string())
                };
                let _ = ptx.send(res);
            });
            wk.createPDFWithConfiguration_completionHandler(None, &block);
        }
    });
    if let Err(e) = r {
        finish(&app, &label, &tx, Err(format!("webview unavailable: {}", e)));
        return;
    }
    let res = match prx.recv_timeout(Duration::from_secs(60)) {
        Ok(r) => r.and_then(|_| {
            if is_pdf(&out) {
                Ok(())
            } else {
                Err("pdf was not written".into())
            }
        }),
        Err(_) => Err("createPDF timed out".into()),
    };
    finish(&app, &label, &tx, res);
}
