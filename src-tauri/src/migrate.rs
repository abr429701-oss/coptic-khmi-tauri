//! One-time import of the previous Electron app's data into the Tauri data dir.
//!
//! Electron stored:
//!   - web localStorage in a Chromium leveldb at "<userData>/Local Storage/leveldb"
//!     (same origin http://127.0.0.1:47839 that this shell serves).
//!   - documents, bible, cache and small settings JSONs directly under <userData>.
//! We copy the plain files and read the leveldb (copied to a temp dir first so we
//! never mutate or lock the live Electron profile), then hand the key/value pairs
//! back as a JSON map the webview seeds into localStorage on first launch.
//! A marker file (electron-import.done) ensures this runs at most once.

use rusty_leveldb::LdbIterator;
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

const MARKER: &str = "electron-import.done";
const ORIGIN_PREFIX: &[u8] = b"_http://127.0.0.1:47839\x00";

/// Runs the import if an Electron profile exists and the marker is absent.
/// Returns the localStorage seed as a JSON object string (None when nothing to seed).
pub fn import_from_electron(data: &Path) -> Option<String> {
    let marker = data.join(MARKER);
    if marker.exists() {
        return None;
    }
    let src = electron_user_data_candidates().into_iter().find(|p| p.is_dir())?;
    let mut files = 0u32;
    for name in ["docs", "cache", "bible"] {
        let from = src.join(name);
        if from.is_dir() {
            files += copy_dir_hardlink(&from, &data.join(name));
        }
    }
    for name in ["background-settings.json", "notification-schedule.json"] {
        let from = src.join(name);
        if from.is_file() && !data.join(name).exists() {
            if fs::copy(&from, data.join(name)).is_ok() {
                files += 1;
            }
        }
    }
    let seed = read_localstorage(&src).unwrap_or_default();
    let _ = fs::write(
        &marker,
        format!("from={} keys={} files={}", src.display(), seed.len(), files),
    );
    if seed.is_empty() {
        None
    } else {
        serde_json::to_string(&seed).ok()
    }
}

fn electron_user_data_candidates() -> Vec<PathBuf> {
    let mut v = Vec::new();
    #[cfg(windows)]
    {
        if let Ok(appdata) = std::env::var("APPDATA") {
            v.push(Path::new(&appdata).join("coptic-dictionary-desktop"));
        }
    }
    #[cfg(target_os = "linux")]
    {
        let base = std::env::var("XDG_CONFIG_HOME")
            .ok()
            .filter(|s| !s.is_empty())
            .map(PathBuf::from)
            .or_else(|| std::env::var("HOME").ok().map(|h| Path::new(&h).join(".config")));
        if let Some(base) = base {
            v.push(base.join("coptic-dictionary-linux"));
        }
    }
    #[cfg(target_os = "macos")]
    {
        if let Ok(home) = std::env::var("HOME") {
            v.push(Path::new(&home).join("Library/Application Support/coptic-dictionary-macos"));
        }
    }
    v
}

fn copy_dir_hardlink(from: &Path, to: &Path) -> u32 {
    let mut n = 0u32;
    if fs::create_dir_all(to).is_err() {
        return 0;
    }
    if let Ok(entries) = fs::read_dir(from) {
        for e in entries.flatten() {
            let path = e.path();
            let dest = to.join(e.file_name());
            match e.file_type() {
                Ok(t) if t.is_dir() => n += copy_dir_hardlink(&path, &dest),
                Ok(t) if t.is_file() => {
                    if !dest.exists()
                        && (fs::hard_link(&path, &dest).is_ok() || fs::copy(&path, &dest).is_ok())
                    {
                        n += 1;
                    }
                }
                _ => {}
            }
        }
    }
    n
}

fn read_localstorage(profile: &Path) -> Option<BTreeMap<String, String>> {
    let ldb = profile.join("Local Storage").join("leveldb");
    if ldb.is_dir() {
        read_localstorage_dir(&ldb)
    } else {
        None
    }
}

fn read_localstorage_dir(ldb: &Path) -> Option<BTreeMap<String, String>> {
    // Copy first: never open (and thereby lock/repair) the live profile.
    let tmp = std::env::temp_dir().join(format!("khmi-ldb-import-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    fs::create_dir_all(&tmp).ok()?;
    for e in fs::read_dir(ldb).ok()?.flatten() {
        if e.file_type().map(|t| t.is_file()).unwrap_or(false) {
            let _ = fs::copy(e.path(), tmp.join(e.file_name()));
        }
    }
    let mut opt = rusty_leveldb::Options::default();
    opt.create_if_missing = false;
    let mut db = rusty_leveldb::DB::open(&tmp, opt).ok()?;
    let mut out = BTreeMap::new();
    if let Ok(mut it) = db.new_iter() {
        let mut kv = (Vec::new(), Vec::new());
        it.seek_to_first();
        while it.valid() {
            it.current(&mut kv.0, &mut kv.1);
            if let Some(rest) = kv.0.strip_prefix(ORIGIN_PREFIX) {
                if let (Some(k), Some(v)) = (decode_script_string(rest), decode_value(&kv.1)) {
                    out.insert(k, v);
                }
            }
            it.advance();
        }
    }
    drop(db);
    let _ = fs::remove_dir_all(&tmp);
    Some(out)
}

/// Chromium localstorage key tail: one encoding byte then the script key
/// (0x01 = 8-bit/latin-1 bytes, 0x00 = UTF-16LE).
fn decode_script_string(raw: &[u8]) -> Option<String> {
    match raw.first()? {
        0x01 => Some(String::from_utf8_lossy(&raw[1..]).into_owned()),
        0x00 => {
            let units: Vec<u16> = raw[1..]
                .chunks_exact(2)
                .map(|c| u16::from_le_bytes([c[0], c[1]]))
                .collect();
            String::from_utf16(&units).ok()
        }
        _ => None,
    }
}

fn decode_value(raw: &[u8]) -> Option<String> {
    decode_script_string(raw)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_localstorage_pairs_for_app_origin() {
        let dir = std::env::temp_dir().join(format!("khmi-ldb-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        {
            let mut db =
                rusty_leveldb::DB::open(&dir, rusty_leveldb::Options::default()).unwrap();
            let put = |db: &mut rusty_leveldb::DB, key: &str, value: &str| {
                let mut k = ORIGIN_PREFIX.to_vec();
                k.push(0x01);
                k.extend_from_slice(key.as_bytes());
                let mut v = vec![0x01u8];
                v.extend_from_slice(value.as_bytes());
                db.put(&k, &v).unwrap();
            };
            put(&mut db, "@coptic/favourites", "[\"agape\"]");
            put(&mut db, "@coptic/history", "[\"nim\"]");
            put(&mut db, "@khmi/selected_book_id", "MARK");
            // Foreign origin must be ignored.
            let mut k = b"_http://localhost:8081\x00".to_vec();
            k.push(0x01);
            k.extend_from_slice(b"@coptic/favourites");
            let mut v = vec![0x01u8];
            v.extend_from_slice(b"WRONG");
            db.put(&k, &v).unwrap();
            db.flush().unwrap();
        }
        let map = read_localstorage_dir(&dir).expect("read failed");
        assert_eq!(map.get("@coptic/favourites").unwrap(), "[\"agape\"]");
        assert_eq!(map.get("@coptic/history").unwrap(), "[\"nim\"]");
        assert_eq!(map.get("@khmi/selected_book_id").unwrap(), "MARK");
        assert_eq!(map.len(), 3, "foreign-origin key must not be imported");
        let _ = fs::remove_dir_all(&dir);
    }
}
