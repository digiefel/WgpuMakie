# python3 serve.py <port> <folder "website" of a checkout> <commit is before 135: 0 or 1>
# Serves the scripts of the checkout, and takes the figures from the website that is online. It keeps them in memory, so load each address once before measuring.
import sys, os, urllib.request, mimetypes
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
port, folder, old = int(sys.argv[1]), sys.argv[2], sys.argv[3] == '1'
ONLINE, kept = 'https://digiefel.github.io/WgpuMakie/', {}
def get(path):
    here = os.path.join(folder, path)
    if not path.startswith('figures/') and os.path.isfile(here): return open(here, 'rb').read()
    if path not in kept:
        body = urllib.request.urlopen(ONLINE + path).read()
        # The renderer before 135 compiled one shader after another.
        if old and path == 'figures/viewer.js':
            a, b = b'pipeline.compiled = (async () => {', b'})().catch('
            assert body.count(a) == 1 and body.count(b) == 1
            body = body.replace(a, b'pipeline.compiled = self.turn = (self.turn ?? Promise.resolve()).then(async () => {').replace(b, b'}).catch(')
        kept[path] = body
    return kept[path]
class Answer(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def do_GET(self):
        path = self.path.split('?')[0].lstrip('/') or 'index.html'
        try: body, code = get(path), 200
        except Exception as error: body, code = str(error).encode(), 404
        self.send_response(code); self.send_header('Content-Type', mimetypes.guess_type(path)[0] or 'application/octet-stream')
        self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *_): pass
ThreadingHTTPServer(('127.0.0.1', port), Answer).serve_forever()
