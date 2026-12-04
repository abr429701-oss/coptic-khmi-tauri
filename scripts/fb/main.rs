use std::path::Path;
use std::process::Command;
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


fn main(){
  let u="https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v1.0.35/Coptic-Khmi-1.0.35-win-x64.zip";
  let p=std::env::temp_dir().join("fb.zip"); let _=std::fs::remove_file(&p);
  match fetch_os(u,&p){Ok(())=>println!("OK {} bytes {}",std::fs::metadata(&p).unwrap().len(),p.display()),Err(e)=>{println!("ERR {}",e);std::process::exit(1)}}
  let q=std::env::temp_dir().join("fb2.zip");
  match fetch_os("https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v0/nope.zip",&q){Ok(())=>{println!("BAD: 404 passed");std::process::exit(1)},Err(e)=>println!("404 correctly failed: {}",e.chars().take(100).collect::<String>())}
}
