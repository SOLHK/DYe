#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "SKIP: Foundation/NSURLSession download tests require macOS" >&2
  exit 77
fi
# Compile before starting the HTTP fixture. Do not keep a readiness/port file in
# macOS TMPDIR across compiler subprocesses, and never pass an empty port to the test.
output=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-media-tests.XXXXXX")
cleanup() { rm -rf "$output"; }
trap cleanup EXIT
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror=implicit-function-declaration \
  -DDK_VERSION="@\"$version\"" -I src/Shared -I src/Features/MediaSave -I src/Features/VideoQuality \
  tests/media_original_download_test.m \
  src/Features/MediaSave/DKMediaSelect.m src/Features/MediaSave/DKMediaSaveItem.m \
  src/Features/MediaSave/DKMediaDownloader.m src/Features/VideoQuality/DKOriginalVideoTypes.m \
  -framework Foundation -o "$output/media-original-download-test"
# One parent owns both the real HTTP server and the test subprocess. The socket's
# actual bound port is passed in memory; no background-shell or temporary-file handshake.
python3 - "$output/media-original-download-test" <<'PY'
import http.server
import json
import subprocess
import sys
import threading
import urllib.parse

observed = []
lock = threading.Lock()
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        sensitive = bool(self.headers.get('Cookie') or self.headers.get('Authorization'))
        with lock:
            observed.append({'path': path, 'sensitive_headers': sensitive})
        status = 403 if path == '/expired' else 200
        body = b'LOW' if path == '/low' else b'GOOD'
        if sensitive:
            body = b'SENSITIVE_HEADERS_RECEIVED'
        try:
            self.send_response(status)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
server.daemon_threads = True
port = server.server_port
if not 1 <= port <= 65535:
    raise RuntimeError('HTTP fixture did not obtain a valid listening port')
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
code = 1
try:
    result = subprocess.run([sys.argv[1], f'http://127.0.0.1:{port}'], check=False, timeout=45)
    code = result.returncode
    with lock:
        requests = list(observed)
    if code == 0 and [entry['path'] for entry in requests[:3]] != ['/expired', '/low', '/good']:
        print('FAIL: real HTTP fixture did not observe the required fallback chain', file=sys.stderr)
        code = 1
    if code != 0:
        # Paths only: signed query parameters are intentionally omitted.
        print('HTTP fixture observations: ' + json.dumps(requests), file=sys.stderr)
except subprocess.TimeoutExpired:
    print('FAIL: downloader test subprocess exceeded its bounded runtime', file=sys.stderr)
finally:
    server.shutdown()
    server.server_close()
    thread.join(timeout=2)
sys.exit(code)
PY
