"""Integration check using the installed engine/Flash. Uses an isolated test profile.

Build Release first, then: python windows-client/tests/smoke.py
No game account, password, or live website is involved.
"""
import http.server
import json
import os
from pathlib import Path
import struct
import subprocess
import threading


def tag(kind, data=b""):
    if len(data) < 63:
        return struct.pack("<H", (kind << 6) | len(data)) + data
    return struct.pack("<HI", (kind << 6) | 63, len(data)) + data


def flash_probe():
    # A minimal SWF7 executes ActionGetURL in Flash's AVM1 interpreter.
    # Callback proves the plugin actually executed bytecode, not only advertised it.
    bits = "01110" + "".join(format(n & 0x3FFF, "014b") for n in (0, 8000, 0, 2000))
    bits += "0" * (-len(bits) % 8)
    rect = int(bits, 2).to_bytes(len(bits) // 8, "big")
    url = b"javascript:window.flashExecuted=true;void(0)\0_self\0"
    action = b"\x83" + struct.pack("<H", len(url)) + url + b"\x00"
    body = rect + struct.pack("<HH", 12 << 8, 1)
    # A filled rectangle verifies rendered pixels, not just plugin execution.
    edges = '000011' + '00001' + '00' + '1'
    for vertical, distance, width in [(0, 8000, 14), (1, 2000, 12), (0, -8000, 14), (1, -2000, 12)]:
        edges += '11' + format(width - 2, '04b') + '0' + str(vertical) + format(distance & ((1 << width) - 1), f'0{width}b')
    edges += '000000'
    edges += '0' * (-len(edges) % 8)
    shape = struct.pack('<H', 1) + rect + bytes([1, 0, 40, 150, 80, 0, 0x10]) + int(edges, 2).to_bytes(len(edges) // 8, 'big')
    body += tag(9, bytes([40, 150, 80])) + tag(2, shape) + tag(4, struct.pack('<HH', 1, 1) + b'\x00') + tag(12, action) + tag(1) + tag(0)
    return b"FWS\x07" + struct.pack("<I", 8 + len(body)) + body


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/probe.swf":
            data, mime = flash_probe(), "application/x-shockwave-flash"
        else:
            setup = """
              document.cookie='wartune_test_session=kept; path=/';
              document.cookie='wartune_test_persistent=kept; max-age=86400; path=/';
              localStorage.setItem('wartune_test_storage','kept');
            """ if self.path == "/write" else ""
            received = "wartune_test_httponly=kept" in self.headers.get("Cookie", "")
            data = ("""<!doctype html><html><head><title>Wartune Desktop self-test</title></head>
            <body style="font:20px Segoe UI;padding:30px"><h1>Wartune Desktop self-test</h1>
            <p>Checking Flash execution and saved login storage.</p>
            <script>window.flashExecuted=false;window.httpOnlyReceived=""" + str(received).lower() + ";" + setup + """</script>
            <object type="application/x-shockwave-flash" data="/probe.swf" width="400" height="100">
              <param name="movie" value="/probe.swf"><param name="allowScriptAccess" value="always">
              <param name="wmode" value="window">
            </object></body></html>""").encode()
            mime = "text/html; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        if self.path == "/write":
            self.send_header("Set-Cookie", "wartune_test_httponly=kept; Path=/; HttpOnly")
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[2]
    exe = root / "build/windows-native/Release/WartuneDesktop.exe"
    profile = Path(os.environ["LOCALAPPDATA"]) / "Invnty/WartuneDesktop-Test"
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 18763), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        for mode in ("write", "read"):
            result = profile / f"{mode}-result.json"
            if result.exists():
                result.unlink()
            run = subprocess.run([str(exe), f"--self-test-{mode}"], timeout=35)
            print(mode, "exit", run.returncode)
            if result.exists():
                print(json.dumps(json.loads(result.read_text()), indent=2))
            if run.returncode != 0:
                raise SystemExit("Self-test failed")
    finally:
        server.shutdown()
