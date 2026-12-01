// Pack the whole exported web app (src/dist) into one brotli blob that the shell
// binary embeds (include_bytes!), so the shipped zip holds only the executable.
// Format: "KHMIPACK" u32 count, then per file: u16 nameLen, name, u32 size, bytes.
// Also copies the Bible pack next to it for embedding. Run after pack-bible.js.
const fs = require('fs'), path = require('path'), zlib = require('zlib');
const repo = path.join(__dirname, '..');
const dist = path.join(repo, 'src', 'dist');
const out = path.join(repo, 'src-tauri');
if (!fs.existsSync(path.join(dist, 'bible.pack.br'))) {
  console.error('src/dist/bible.pack.br missing; run pack-bible.js first');
  process.exit(1);
}
const entries = [];
(function walk(dir, rel) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const r = rel ? rel + '/' + e.name : e.name;
    const f = path.join(dir, e.name);
    if (e.isDirectory()) walk(f, r);
    else if (r !== 'bible.pack.br') entries.push([r, f]);
  }
})(dist, '');
const head = Buffer.alloc(12);
head.write('KHMIPACK', 0, 'ascii');
head.writeUInt32LE(entries.length, 8);
const parts = [head];
let raw = 12;
for (const [r, f] of entries) {
  const name = Buffer.from(r.replace(/\\/g, '/'), 'utf8');
  const data = fs.readFileSync(f);
  const h = Buffer.alloc(6);
  h.writeUInt16LE(name.length, 0);
  h.writeUInt32LE(data.length, 2);
  parts.push(h, name, data);
  raw += 6 + name.length + data.length;
}
const pack = zlib.brotliCompressSync(Buffer.concat(parts), {
  params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 9 },
});
fs.writeFileSync(path.join(out, 'app.pack.br'), pack);
fs.copyFileSync(path.join(dist, 'bible.pack.br'), path.join(out, 'bible.pack.br'));
console.log('app pack:', entries.length, 'files,', (raw / 1e6).toFixed(1), 'MB raw ->', (pack.length / 1e6).toFixed(2), 'MB');
