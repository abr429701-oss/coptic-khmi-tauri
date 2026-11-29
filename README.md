# Coptic Khmi - desktop shell (Tauri)

Rust shell that serves the exported web app on http://127.0.0.1:47839 and
provides the native bridges (filesystem, background notifications, in-app
updates, print-to-PDF, Electron data import). The web app is built from the
platform frontend repos (coptic-dictionary-desktop / -linux / -macos) by
`scripts/build-web.sh`.

## Platform requirements

- **Windows**: WebView2 Runtime. Present by default on Windows 10 (1803+) with
  current updates and on all Windows 11. The app needs it both to render and
  for PDF export (ICoreWebView2_7 PrintToPdf, runtime from ~2021 or newer).
  Notification toasts use the `khmi-open:` protocol registered under HKCU, so
  no admin rights are needed at install or runtime.
- **Linux**: webkit2gtk-4.1 and GTK 3 (`libwebkit2gtk-4.1-0`, `libgtk-3-0` on
  Debian/Ubuntu; preinstalled on most desktop distributions). Notification
  clicks use the freedesktop Notifications spec (default action); on minimal
  window managers without a notification daemon the toast simply does not
  appear and the in-app banner remains the visible notice.
- **macOS**: unsigned build. First open: right-click the app, choose Open,
  then confirm. (Gatekeeper blocks double-click open for unsigned apps on
  first launch only.) PDF export uses WKWebView createPDF (macOS 11+).
  Notification click relies on the system default of activating the app.

## Updating installed builds

`latest-{windows,macos,linux}.json` in the coptic-khmi-updates repo is the
update feed. The app compares versions, downloads the zip through
`khmiUpdate.downloadAndStage` with sha256 verification, and `relaunch` runs a
small swap script that replaces the install directory and restarts the app.
Electron 1.0.16 installs accept the same zip layout, so pointing the feeds at
a Tauri build migrates them in-app.

## First-run data import

On first launch the shell looks for the previous Electron profile
(`%APPDATA%/coptic-dictionary-desktop`, `~/.config/coptic-dictionary-linux`,
`~/Library/Application Support/coptic-dictionary-macos`), copies documents,
bible and cache (hardlinks where possible) and imports the web localStorage
(favourites, history, settings) from the Electron leveldb. A marker file
(`electron-import.done`) makes it run once; existing keys in the new profile
are never overwritten.
