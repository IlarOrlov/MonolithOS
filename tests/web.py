"""A web server on the host, at 10.0.2.2 as the virtual machine sees it."""
import contextlib
import http.server
import threading


@contextlib.contextmanager
def web(respond):
    """An HTTP server on the host; respond(handler) answers GET requests."""
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            respond(self)

        def reply(self, code, body=b"", length=True, **headers):
            self.send_response(code)
            for name, value in headers.items():
                self.send_header(name.replace("_", "-"), value)
            if length:
                self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    class Server(http.server.ThreadingHTTPServer):
        request_queue_size = 128
    server = Server(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield server.server_address[1]
    finally:
        server.shutdown()
