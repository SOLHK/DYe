#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "SKIP: Foundation/NSURLSession download tests require macOS" >&2
  exit 77
fi
output=$(mktemp -d "${TMPDIR:-/tmp}/dye-media-tests.XXXXXX")
server_pid=""
cleanup() {
  if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; fi
  rm -rf "$output"
}
trap cleanup EXIT
python3 - "$output/port" <<'PY' &
import http.server, pathlib, sys
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        status = 403 if self.path.startswith('/expired') else 200
        body = b'LOW' if self.path.startswith('/low') else b'GOOD'
        if self.headers.get('Cookie') or self.headers.get('Authorization'):
            body = b'SENSITIVE_HEADERS_RECEIVED'
        self.send_response(status)
        self.send_header('Content-Type', 'application/octet-stream')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        try: self.wfile.write(body)
        except BrokenPipeError: pass
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
pathlib.Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
PY
server_pid=$!
for attempt in {1..100}; do
  [[ -s "$output/port" ]] && break
  sleep 0.05
done
[[ -s "$output/port" ]]
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror=implicit-function-declaration \
  -DDK_VERSION="@\"$version\"" -I src/Shared -I src/Features/MediaSave -I src/Features/VideoQuality \
  tests/media_original_download_test.m \
  src/Features/MediaSave/DKMediaSelect.m src/Features/MediaSave/DKMediaSaveItem.m \
  src/Features/MediaSave/DKMediaDownloader.m src/Features/VideoQuality/DKOriginalVideoTypes.m \
  -framework Foundation -o "$output/media-original-download-test"
"$output/media-original-download-test" "http://127.0.0.1:$(cat "$output/port")"
