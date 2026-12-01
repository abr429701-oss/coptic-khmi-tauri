#!/usr/bin/env bash
set -euo pipefail
cd src
sed -i.bak "s/\"version\": \"[0-9.]*\"/\"version\": \"$VERSION\"/" package.json app.json
npm ci --ignore-scripts --no-audit --no-fund || npm install --legacy-peer-deps --ignore-scripts --no-audit --no-fund
npm install --no-save --ignore-scripts --legacy-peer-deps --no-audit --no-fund typescript@~5.9.2 @types/react@~19.1.10 || true
EXPO_PUBLIC_APP_VERSION=$VERSION npx expo export -p web
node ../scripts/fix-web-assets.js
node scripts/pack-bible.js
node ../scripts/pack-dist.js
ls dist | head; du -sh dist
