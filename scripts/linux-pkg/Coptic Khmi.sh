#!/bin/bash
# Coptic Khmi launcher: installs the WebKit library if missing, then opens the app.
DIR="$(cd "$(dirname "$0")" && pwd)"
if ! ldconfig -p 2>/dev/null | grep -q 'libwebkit2gtk-4.1.so.0'; then
  echo "Coptic Khmi needs the WebKit library (libwebkit2gtk-4.1-0)."
  echo "Installing it now (you may be asked for your password once)..."
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update && sudo apt-get install -y libwebkit2gtk-4.1-0
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y webkit2gtk4.1
  elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -S --needed webkit2gtk-4.1
  else
    echo "Please install libwebkit2gtk-4.1 with your package manager, then run this file again."
    exit 1
  fi
fi
exec "$DIR/coptic-dictionary-linux" "$@"
