"""Feed bytes without playable frames over ADB. Only use the muted benchmark APK."""
import contextlib
import http.server
import re
import threading
import time

import device_test as tv


class Trickle(tv.FixtureHandler):
    def do_GET(self):
        if self.path != "/hevc.mkv" or not self.server.stalls:
            return super().do_GET()
        self.server.stalls -= 1
        clip = tv.root / "hevc.mkv"
        self.send_response(200)
        self.send_header("Content-Length", str(clip.stat().st_size))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", "video/x-matroska")
        self.end_headers()
        # Keep the socket alive beyond a normal read timeout without
        # delivering enough of the header to start the player.
        with clip.open("rb") as f, contextlib.suppress(BrokenPipeError, ConnectionResetError):
            for _ in range(180):
                self.wfile.write(f.read(1))
                time.sleep(.2)


with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Trickle) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    port = tv.adb("reverse", "tcp:0", f"tcp:{server.server_port}")
    try:
        for stalls, offset, button in [(1, 0, None), (2, 15000, "DPAD_CENTER"), (2, 15000, "DPAD_LEFT")]:
            server.stalls = stalls
            tv.since = tv.adb("shell", r"date +%m-%d\ %H:%M:%S.%3N")
            tv.adb("shell", "am", "start", "-W", "-n", tv.component, "-a", "android.intent.action.VIEW",
                   "-d", f"http://127.0.0.1:{port}/hevc.mkv", "--ez", "probe", "true",
                   "--el", "probeOffset", str(offset))
            tv.wait_for(f"buffer retry position={offset}", 23)
            if button:
                before = tv.wait_for("buffer actions", 18)
                assert before.count("buffer retry position=") == 1 and "firstMs=" not in before, before
                tv.key(button)
            tv.wait_for("firstMs=", 18)
            log = tv.wait_for("audio advancing|rendered=.*audio=true")
            positions = re.findall(r"buffer retry position=(\d+)", log)
            expected = 0 if button == "DPAD_LEFT" else offset
            assert list(map(int, positions)) == ([offset, expected] if button else [offset]), log
            frame = re.search(r"firstMs=(\d+) video=.*? position=(\d+)", log)
            assert frame and abs(int(frame[2])-expected) < 1500 and "in-app error" not in log, log
            print(button or "automatic", frame[0], "audio advancing", flush=True)
            tv.key("BACK")
    finally:
        tv.adb("reverse", "--remove", f"tcp:{port}")
