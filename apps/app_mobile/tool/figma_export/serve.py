"""Serves a folder on localhost with CORS, so the Figma page can fetch the
export from it: python3 serve.py <folder> [port]."""
import functools
import http.server
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Private-Network', 'true')
        self.send_header('Cache-Control', 'no-store')
        super().end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header('Access-Control-Allow-Methods', 'GET, OPTIONS')
        self.send_header('Access-Control-Allow-Headers', '*')
        self.end_headers()

    def log_message(self, *args):
        pass


folder = sys.argv[1]
port = int(sys.argv[2]) if len(sys.argv) > 2 else 8765
handler = functools.partial(Handler, directory=folder)
print(f'Serving {folder} on http://127.0.0.1:{port} (Ctrl-C to stop)')
http.server.ThreadingHTTPServer(('127.0.0.1', port), handler).serve_forever()
