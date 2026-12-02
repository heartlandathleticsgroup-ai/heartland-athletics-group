import argparse
from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler

class LocalHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy","default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'none'; frame-src 'self'; form-action 'none'")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18763)
    parser.add_argument("--directory", default=".")
    args = parser.parse_args()
    ThreadingHTTPServer(("127.0.0.1", args.port), partial(LocalHandler, directory=args.directory)).serve_forever()
