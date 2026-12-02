from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
class LocalHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy","default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'none'; frame-src 'self'; form-action 'none'")
        super().end_headers()
ThreadingHTTPServer(("127.0.0.1",18763),LocalHandler).serve_forever()
