"""Bundle the tablet as a single local file, without runtime dependencies."""
from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]/"tablet"
def source(f):
    return (root/f).read_text(encoding='utf8')
out=source("index.template")
for token,files in {"CSS":["style.css"],"MODEL":["physics.js"],"APP":["paint.js","maze.js","app.js"]}.items():
    marker="/*"+token+"*/"
    assert out.count(marker)==1
    out=out.replace(marker,"\n"+"\n".join(map(source,files))+"\n")
assert "connect-src 'none'" in out
assert not re.search(r'\b(fetch|WebSocket|EventSource|postMessage|sendBeacon|XMLHttpRequest|RTCPeerConnection|importScripts)\s*\(|<script[^>]+src|<link\s',out)
ids=re.findall(r'\sid="([^"]+)"',out)
assert len(ids)==len(set(ids)), 'Duplicate DOM ids'
dest=root/"ORACLE.html"
dest.write_bytes(out.encode('utf8'))
print(dest, dest.stat().st_size, "bytes")
