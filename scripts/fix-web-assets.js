// electron-builder's file collector strips any directory named node_modules,
// including the fonts expo export places under dist/assets/node_modules.
// Move them to dist/assets/vendor and rewrite references in the JS bundles.
const fs = require('fs');
const path = require('path');
const SRC = path.join('dist', 'assets', 'node_modules');
const DST = path.join('dist', 'assets', 'vendor');
if (fs.existsSync(SRC)) {
  fs.rmSync(DST, { recursive: true, force: true });
  fs.renameSync(SRC, DST);
}
let touched = 0;
function walk(d) {
  for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    const f = path.join(d, e.name);
    if (e.isDirectory()) walk(f);
    else if (/\.(js|html|json|css)$/.test(e.name)) {
      const s = fs.readFileSync(f, 'utf8');
      if (s.includes('assets/node_modules')) {
        fs.writeFileSync(f, s.split('assets/node_modules').join('assets/vendor'));
        touched++;
      }
    }
  }
}
walk('dist');
console.log(`fix-web-assets: rewrote ${touched} file(s)`);
