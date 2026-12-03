Coptic Khmi for Linux — How to run it
======================================

QUICK START (Ubuntu / Debian and derivatives):
1. Open a Terminal in this folder.
2. Install the WebKit library the app needs (one time only):

   sudo apt update && sudo apt install -y libwebkit2gtk-4.1-0

3. Make the app executable (one time only):

   chmod +x coptic-dictionary-linux

4. Run it:

   ./coptic-dictionary-linux

IF THE APP DOES NOT OPEN:
Almost always the WebKit library is missing — run step 2 again.
On Ubuntu 22.04 and newer the package is in the normal repositories.
On Fedora:   sudo dnf install webkit2gtk4.1
On Arch:     sudo pacman -S webkit2gtk-4.1

EASIER OPTION: run "Coptic Khmi.sh" instead — it checks the WebKit
library, installs it if missing (asks for your password once),
then opens the app.

NO-INSTALL OPTION: the full dictionary also runs as a web app. Open
https://abr429701-oss.github.io/coptic-dictionary-web/ in your browser.
