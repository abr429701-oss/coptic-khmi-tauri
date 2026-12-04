#!/usr/bin/env python3
# usage: lsq.py KEY DIR [DIR...]  -> prints JSON {"found":bool,"len":int|null,"file":str,"raw":int}
# Reads one localStorage key from every sqlite store under the dirs (WebKit stores).
import sys, os, json, sqlite3, glob, shutil, tempfile
key = sys.argv[1]
dirs = sys.argv[2:]
cands = []
for d in dirs:
    for root, _, files in os.walk(d):
        for f in files:
            if f.endswith('.localstorage') or f.endswith('.sqlite3') or f == 'localstorage.sqlite3':
                cands.append(os.path.join(root, f))
best = {"found": False, "len": None, "file": "", "raw": 0, "stores": len(cands)}
for p in cands:
    try:
        tmp = tempfile.mkdtemp()
        for ext in ('', '-wal', '-shm'):
            if os.path.exists(p + ext):
                shutil.copy(p + ext, os.path.join(tmp, os.path.basename(p) + ext))
        con = sqlite3.connect(os.path.join(tmp, os.path.basename(p)))
        row = con.execute("SELECT value FROM ItemTable WHERE key=?", (key,)).fetchone()
        con.close()
        shutil.rmtree(tmp, ignore_errors=True)
        if not row:
            continue
        v = row[0]
        if isinstance(v, str):
            v = v.encode('utf-8', 'surrogatepass')
        txt = None
        for enc in ('utf-16le', 'utf-8', 'latin-1'):
            try:
                t = v.decode(enc).replace('\x00', '')
                json.loads(t)
                txt = t
                break
            except Exception:
                continue
        if txt is None:
            t = v.replace(b'\x00', b'').decode('utf-8', 'ignore')
            best = {"found": True, "len": None, "file": p, "raw": len(v), "stores": len(cands)}
            continue
        obj = json.loads(txt)
        if isinstance(obj, str):
            try: obj = json.loads(obj)
            except Exception: pass
        n = len(obj) if isinstance(obj, (list, dict)) else None
        best = {"found": True, "len": n, "file": p, "raw": len(v), "stores": len(cands), "type": type(obj).__name__}
        break
    except Exception as e:
        best["err"] = str(e)[:100]
print(json.dumps(best))
