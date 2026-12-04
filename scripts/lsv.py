#!/usr/bin/env python3
# usage: lsv.py KEY N DIR [DIR...] -> prints the first N values of a list-valued localStorage key
import sys, os, json, sqlite3, shutil, tempfile
key = sys.argv[1]
n = int(sys.argv[2])
dirs = sys.argv[3:]
cands = []
for d in dirs:
    for root, _, files in os.walk(d):
        for f in files:
            if f.endswith('.localstorage') or f.endswith('.sqlite3') or f == 'localstorage.sqlite3':
                cands.append(os.path.join(root, f))
out = ""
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
        for enc in ('utf-16le', 'utf-8', 'latin-1'):
            try:
                t = v.decode(enc).replace('\x00', '')
                obj = json.loads(t)
                if isinstance(obj, str):
                    obj = json.loads(obj)
                if isinstance(obj, list):
                    out = "\t".join(str(x) for x in obj[:n])
                break
            except Exception:
                continue
        if out:
            break
    except Exception:
        continue
print(out)
