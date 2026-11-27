#!/usr/bin/env bash
set -euo pipefail
cd src
sed -i.bak "s/\"version\": \"[0-9.]*\"/\"version\": \"$VERSION\"/" package.json app.json
npm ci --ignore-scripts --no-audit --no-fund || npm install --legacy-peer-deps --ignore-scripts --no-audit --no-fund
EXPO_PUBLIC_APP_VERSION=$VERSION npx expo export -p web
node ../scripts/fix-web-assets.js
node scripts/pack-bible.js
ls dist | head; du -sh dist
