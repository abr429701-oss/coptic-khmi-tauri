// In-app update staging for the zip distribution (same flow and swap scripts as electron/updater.js).
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

fn exe() -> PathBuf {
    std::env::current_exe().unwrap_or_default()
}

fn install_root() -> Option<PathBuf> {
    let e = exe();
    if cfg!(target_os = "macos") {
        let s = e.to_string_lossy().to_string();
        let i = s.find(".app/")?;
        Some(PathBuf::from(&s[..i + 4]))
    } else {
        e.parent().map(|p| p.to_path_buf())
    }
}

fn staging_dir() -> PathBuf {
    let base = install_root()
        .and_then(|r| r.parent().map(|p| p.to_path_buf()))
        .unwrap_or_else(|| crate::shared().data.clone());
    base.join(".khmi-update-staging")
}

fn pick_arch(v: &Value) -> Option<String> {
    match v {
        Value::Null => None,
        Value::String(s) => Some(s.clone()),
        Value::Object(o) => {
            let a = if cfg!(target_arch = "aarch64") { "arm64" } else { "x64" };
            o.get(a).and_then(|x| x.as_str()).map(String::from)
        }
        _ => None,
    }
}

fn preflight_environment() -> Result<(), String> {
    let root = install_root().ok_or("unsupported install layout")?;
    let parent = root.parent().ok_or("unsupported install layout")?.to_path_buf();
    for p in [&root, &parent] {
        let probe = p.join(".khmi-write-probe");
        if fs::write(&probe, b"x").is_err() {
            return Err(format!("install location is not writable: {}", p.display()));
        }
        let _ = fs::remove_file(&probe);
    }
    Ok(())
}


fn short(s: &str) -> String {
    s.chars().take(160).collect()
}

fn fetch_builtin(url: &str, zip_path: &Path) -> Result<(), String> {
    let resp = ureq::AgentBuilder::new()
        .redirects(8)
        .timeout_connect(std::time::Duration::from_secs(20))
        .timeout_read(std::time::Duration::from_secs(45))
        .build()
        .get(url)
        .set("User-Agent", "CopticKhmi-Desktop-Updater")
        .call()
        .map_err(|e| e.to_string())?;
    let mut rd = resp.into_reader();
    let mut out = fs::File::create(zip_path).map_err(|e| e.to_string())?;
    let mut buf = vec![0u8; 128 * 1024];
    loop {
        let n = rd.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        out.write_all(&buf[..n]).map_err(|e| e.to_string())?;
    }
    Ok(())
}

// OS download stack: honours the system proxy and the system certificate store.
fn fetch_os(url: &str, zip_path: &Path) -> Result<(), String> {
    let dest = zip_path.to_string_lossy().to_string();
    let out = if cfg!(target_os = "windows") {
        let script = format!(
            "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $ProgressPreference='SilentlyContinue'; $w=New-Object System.Net.WebClient; $w.Proxy=[System.Net.WebRequest]::GetSystemWebProxy(); $w.Proxy.Credentials=[System.Net.CredentialCache]::DefaultCredentials; $w.Headers.Add('User-Agent','CopticKhmi-Desktop-Updater'); $w.DownloadFile('{}','{}')",
            url.replace('\'', ""),
            dest.replace('\'', "''")
        );
        let mut c = Command::new("powershell");
        c.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", &script]);
        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            c.creation_flags(0x08000000);
        }
        c.output()
    } else {
        Command::new("curl").args(["-fsSL", "--retry", "2", "--connect-timeout", "20", "-o", &dest, url]).output()
    };
    match out {
        Ok(o) if o.status.success() && zip_path.exists() => Ok(()),
        Ok(o) => Err(String::from_utf8_lossy(&o.stderr).trim().to_string()),
        Err(e) => Err(e.to_string()),
    }
}

pub fn download_and_stage(url_v: &Value, sha_v: &Value) -> Result<Value, String> {
    preflight_environment()?;
    let url = pick_arch(url_v).ok_or_else(|| "no update payload for this architecture".to_string())?;
    let sha = pick_arch(sha_v).ok_or("update requires a sha256 for this architecture")?;
    if !(url.starts_with("http://") || url.starts_with("https://")) {
        return Err("update url must be http(s)".into());
    }
    let dir = staging_dir();
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let zip_path = dir.join("update.zip");
    // Built-in client first; if it fails (proxy, antivirus HTTPS scanning, custom root
    // certificates: it does not use the OS network stack) fall back to the OS downloader.
    let forced = std::env::var("KHMI_UPDATER_FORCE_FALLBACK").is_ok();
    let first = if forced { Err("forced fallback".to_string()) } else { fetch_builtin(&url, &zip_path) };
    if let Err(e1) = first {
        let _ = fs::remove_file(&zip_path);
        if let Err(e2) = fetch_os(&url, &zip_path) {
            let _ = fs::remove_file(&zip_path);
            return Err(format!("download failed: {} | fallback: {}", short(&e1), short(&e2)));
        }
    }
    {
        let mut f = fs::File::open(&zip_path).map_err(|e| format!("cannot read downloaded file: {}", e))?;
        let mut hasher = Sha256::new();
        let mut buf = vec![0u8; 128 * 1024];
        loop {
            let n = f.read(&mut buf).map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            hasher.update(&buf[..n]);
        }
        let actual: String = hasher.finalize().iter().map(|b| format!("{:02x}", b)).collect();
        if !actual.eq_ignore_ascii_case(&sha) {
            let _ = fs::remove_file(&zip_path);
            return Err(format!("sha256 mismatch: expected {} got {}", sha, actual));
        }
    }
    let extracted = dir.join("extracted");
    let _ = fs::remove_dir_all(&extracted);
    fs::create_dir_all(&extracted).map_err(|e| e.to_string())?;
    extract_zip(&zip_path, &extracted)?;
    let _ = fs::remove_file(&zip_path);
    let kind = preflight_staged(&extracted)?;
    Ok(json!({ "root": extracted.to_string_lossy(), "kind": kind }))
}

fn extract_zip(zip_path: &Path, dest: &Path) -> Result<(), String> {
    let f = fs::File::open(zip_path).map_err(|e| e.to_string())?;
    let mut ar = zip::ZipArchive::new(f).map_err(|e| e.to_string())?;
    for i in 0..ar.len() {
        let mut file = ar.by_index(i).map_err(|e| e.to_string())?;
        let rel = match file.enclosed_name() {
            Some(p) => p.to_path_buf(),
            None => continue,
        };
        let out = dest.join(rel);
        if file.is_dir() {
            fs::create_dir_all(&out).map_err(|e| e.to_string())?;
            continue;
        }
        if let Some(p) = out.parent() {
            fs::create_dir_all(p).map_err(|e| e.to_string())?;
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            if let Some(mode) = file.unix_mode() {
                if file.is_symlink() {
                    let mut target = String::new();
                    file.read_to_string(&mut target).map_err(|e| e.to_string())?;
                    let _ = fs::remove_file(&out);
                    std::os::unix::fs::symlink(target, &out).map_err(|e| e.to_string())?;
                    continue;
                }
                let mut o = fs::File::create(&out).map_err(|e| e.to_string())?;
                std::io::copy(&mut file, &mut o).map_err(|e| e.to_string())?;
                fs::set_permissions(&out, fs::Permissions::from_mode(mode)).ok();
                continue;
            }
        }
        let mut o = fs::File::create(&out).map_err(|e| e.to_string())?;
        std::io::copy(&mut file, &mut o).map_err(|e| e.to_string())?;
    }
    Ok(())
}

fn flat_root(root: &Path) -> PathBuf {
    let entries: Vec<_> = fs::read_dir(root).map(|r| r.filter_map(|e| e.ok()).collect()).unwrap_or_default();
    if entries.len() == 1 && entries[0].path().is_dir() {
        entries[0].path()
    } else {
        root.to_path_buf()
    }
}

fn preflight_staged(root: &Path) -> Result<&'static str, String> {
    if cfg!(target_os = "macos") {
        let app = fs::read_dir(root)
            .map_err(|e| e.to_string())?
            .filter_map(|e| e.ok())
            .find(|e| e.file_name().to_string_lossy().ends_with(".app"))
            .ok_or("staged update has no .app bundle")?;
        let p = app.path();
        let ok = p.join("Contents/Info.plist").exists()
            && fs::read_dir(p.join("Contents/MacOS")).map(|d| d.count() > 0).unwrap_or(false);
        if !ok {
            return Err("staged .app is incomplete".into());
        }
        return Ok("app-bundle");
    }
    let flat = flat_root(root);
    let name = exe().file_name().map(|n| n.to_owned()).unwrap_or_default();
    if !flat.join(&name).exists() {
        return Err(format!("staged update missing executable {}", name.to_string_lossy()));
    }
    Ok("dir")
}

pub fn relaunch(staged: &Value) -> Result<(), String> {
    let root = match staged {
        Value::String(s) => s.clone(),
        Value::Object(o) => o.get("root").and_then(|r| r.as_str()).unwrap_or("").to_string(),
        _ => String::new(),
    };
    if root.is_empty() {
        return Err("bad staged root".into());
    }
    let extracted = PathBuf::from(&root);
    let pid = std::process::id();
    let dir = staging_dir();
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    if cfg!(target_os = "macos") {
        let app_bundle = install_root().ok_or("no install root")?;
        let bak = format!("{}.bak", app_bundle.display());
        let staged_app = fs::read_dir(&extracted)
            .map_err(|e| e.to_string())?
            .filter_map(|e| e.ok())
            .find(|e| e.file_name().to_string_lossy().ends_with(".app"))
            .ok_or("no .app in staged update")?
            .path();
        let script = dir.join("swap-mac.sh");
        let ab = app_bundle.display();
        let sa = staged_app.display();
        let body = format!(
            "#!/bin/sh\nn=0; while kill -0 {pid} 2>/dev/null; do n=$((n+1)); [ $n -gt 90 ] && exit 1; sleep 1; done\nrm -rf \"{bak}\"\nmv \"{ab}\" \"{bak}\" 2>/dev/null && mv \"{sa}\" \"{ab}\" 2>/dev/null\nif [ ! -d \"{ab}\" ]; then rm -rf \"{ab}\"; cp -a \"{sa}\" \"{ab}\"; fi\nif [ ! -d \"{ab}/Contents/MacOS\" ] && [ -d \"{bak}/Contents/MacOS\" ]; then rm -rf \"{ab}\"; mv \"{bak}\" \"{ab}\"; fi\n/usr/bin/open -n \"{ab}\"\nrm -f \"$0\"\n"
        );
        fs::write(&script, body).map_err(|e| e.to_string())?;
        spawn_detached("/bin/sh", &[script.to_string_lossy().to_string()])?;
        crate::shared().app.exit(0);
        return Ok(());
    }
    let exe_path = exe();
    let app_dir = exe_path.parent().ok_or("no app dir")?.to_path_buf();
    let exe_name = exe_path.file_name().unwrap().to_string_lossy().to_string();
    let rootp = flat_root(&extracted);
    let bak = format!("{}.bak", app_dir.display());
    if cfg!(target_os = "windows") {
        let script = dir.join("swap.cmd");
        let ad = app_dir.display();
        let st = rootp.display();
        let lines = vec![
            "@echo off".to_string(),
            format!(":wait & tasklist /fi \"PID eq {pid}\" 2> nul | find \"{pid}\" > nul && (ping 127.0.0.1 -n 2 > nul & goto wait)"),
            format!("if exist \"{bak}\" rmdir /s /q \"{bak}\""),
            format!("move \"{ad}\" \"{bak}\" > nul 2>&1"),
            format!("if exist \"{ad}\" goto copyfallback"),
            format!("move \"{st}\" \"{ad}\" > nul 2>&1"),
            format!("if exist \"{ad}\\{exe_name}\" goto start"),
            ":copyfallback".to_string(),
            format!("if exist \"{ad}\" rmdir /s /q \"{ad}\""),
            format!("robocopy \"{st}\" \"{ad}\" /MIR /NFL /NDL /NJH /NJS > nul"),
            ":start".to_string(),
            format!("if exist \"{ad}\\{exe_name}\" start \"\" \"{ad}\\{exe_name}\""),
            "del \"%~f0\"".to_string(),
        ];
        fs::write(&script, lines.join("\r\n")).map_err(|e| e.to_string())?;
        spawn_detached("cmd.exe", &["/c".to_string(), script.to_string_lossy().to_string()])?;
    } else {
        let script = dir.join("swap.sh");
        let ad = app_dir.display();
        let st = rootp.display();
        let body = format!(
            "#!/bin/sh\nn=0; while kill -0 {pid} 2>/dev/null; do n=$((n+1)); [ $n -gt 90 ] && exit 1; sleep 1; done\nrm -rf \"{bak}\"\nmv \"{ad}\" \"{bak}\" 2>/dev/null && mv \"{st}\" \"{ad}\" 2>/dev/null\nif [ ! -x \"{ad}/{exe_name}\" ]; then rm -rf \"{ad}\"; cp -a \"{st}\" \"{ad}\"; fi\nif [ ! -x \"{ad}/{exe_name}\" ] && [ -x \"{bak}/{exe_name}\" ]; then rm -rf \"{ad}\"; mv \"{bak}\" \"{ad}\"; fi\n\"{ad}/{exe_name}\" &\nrm -f \"$0\"\n"
        );
        fs::write(&script, body).map_err(|e| e.to_string())?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = fs::set_permissions(&script, fs::Permissions::from_mode(0o755));
        }
        spawn_detached("/bin/sh", &[script.to_string_lossy().to_string()])?;
    }
    crate::shared().app.exit(0);
    Ok(())
}

fn spawn_detached(cmd: &str, args: &[String]) -> Result<(), String> {
    let mut c = Command::new(cmd);
    c.args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        c.creation_flags(0x00000008 | 0x08000000); // DETACHED_PROCESS | CREATE_NO_WINDOW
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        c.process_group(0);
    }
    c.spawn().map(|_| ()).map_err(|e| e.to_string())
}

pub fn cleanup_stale_backup() {
    if let Some(root) = install_root() {
        let bak = PathBuf::from(format!("{}.bak", root.display()));
        if bak.exists() {
            let _ = fs::remove_dir_all(&bak);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    // Needs network: downloads a real release asset through the OS fallback path and checks its sha256.
    #[test]
    fn os_fallback_downloads_release_asset() {
        let url = "https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v1.0.35/Coptic-Khmi-1.0.35-linux-x64.zip";
        let p = std::env::temp_dir().join("khmi-fallback-test.zip");
        let _ = fs::remove_file(&p);
        fetch_os(url, &p).expect("os fallback download");
        let bytes = fs::read(&p).unwrap();
        let h: String = Sha256::digest(&bytes).iter().map(|b| format!("{:02x}", b)).collect();
        assert_eq!(h, "63137d59ae301e3c7c63eebc4ca44be5e3d2db5c9cddb27a5e1c1549aa03b608");
        assert!(fetch_os("https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v0/nope.zip", &p.with_extension("x")).is_err());
    }
}
