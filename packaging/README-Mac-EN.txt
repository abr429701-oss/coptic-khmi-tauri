Coptic Khmi for Mac — How to open it (no Apple warning)
========================================================

EASIEST WAY (no warning at all):
1. Open Terminal (Launchpad, then search "Terminal").
2. Paste this one line and press Enter:

   curl -fsSL https://raw.githubusercontent.com/abr429701-oss/coptic-khmi-updates/main/install-mac.sh | sh

   It downloads the latest version for your Mac (Intel or Apple Silicon),
   installs it and opens it. No Apple warning appears, ever.

IF YOU ALREADY DOWNLOADED THIS ZIP:
1. Double-click the zip to extract "Coptic Khmi.app".
2. The first time, macOS may say it "could not verify" the app:
   - macOS 15 (Sequoia) or newer: click Done, then open
     System Settings > Privacy & Security, scroll to the bottom of the
     Security section and click "Open Anyway" next to Coptic Khmi.
   - macOS 14 or older: right-click the app and choose Open, then Open.
   - Or run this once in Terminal:
     xattr -dr com.apple.quarantine ~/Downloads/"Coptic Khmi.app"
     (change the path if the app is somewhere else)

NO-INSTALL OPTION: the full dictionary also runs as a web app. Open
https://abr429701-oss.github.io/coptic-dictionary-web/ in Safari and
choose File > Add to Dock.

Help page (Arabic): https://abr429701-oss.github.io/coptic-dictionary-web/mac.html

The app is safe. Apple shows the warning because the app is not enrolled
in Apple's paid developer program, not because anything is wrong with it.
Updates installed from inside the app never show this warning.
