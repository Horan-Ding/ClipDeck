#!/usr/bin/env python3
"""Loopback-only preview for the generated website, including extensionless OSS objects."""
import argparse
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--directory',type=Path,required=True)
p.add_argument('--port',type=int,default=18761)
a=p.parse_args();root=a.directory.resolve()
class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kwargs):super().__init__(*args,directory=str(root),**kwargs)
    def guess_type(self,path):
        return 'text/html; charset=utf-8' if Path(path).suffix=='' else super().guess_type(path)
    def translate_path(self,path):
        resolved=super().translate_path(path)
        if Path(resolved).exists():return resolved
        url=urlsplit(path).path
        # Flat preview exports emulate the directory objects; actual upload roots
        # already have real directories and use SimpleHTTPRequestHandler normally.
        alternate=None
        if url.rstrip('/').endswith(('/privacy','/support','/private')) and url.endswith('/'):
            alternate=url.rstrip('/')
        if url.endswith(('/privacy/index.html','/support/index.html','/private/index.html')):
            alternate=url[:-len('/index.html')]
        if alternate:
            candidate=super().translate_path(alternate)
            if Path(candidate).is_file():return candidate
        return resolved
    def end_headers(self):
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('X-Robots-Tag','noindex, nofollow')
        super().end_headers()
server=ThreadingHTTPServer(('127.0.0.1',a.port),Handler)
print(f'Remote website preview ready: http://127.0.0.1:{a.port}',flush=True)
try:server.serve_forever()
except KeyboardInterrupt:pass
finally:server.server_close()
