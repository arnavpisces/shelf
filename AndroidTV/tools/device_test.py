"""Run against an installed benchmark APK on the selected TV. No external server or media."""
import argparse
import contextlib
import http.server
import pathlib
import re
import statistics
import subprocess
import threading
import time

root = pathlib.Path(__file__).resolve().parents[1] / "build" / "fixtures"
component = "io.shelf.tv.benchmark/io.shelf.tv.MainActivity"
parser = argparse.ArgumentParser()
parser.add_argument("--serial", required=True)
parser.add_argument("--adb", default="adb")
parser.add_argument("--quick",action="store_true")
parser.add_argument("--runs", type=int, default=1)
parser.add_argument("clips", nargs="*")
args = parser.parse_args()


class FixtureHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        name = self.path[1:]
        if not re.fullmatch(r"[a-z0-9_-]+\.(mkv|mp4|ts|m3u8|mpd|m4s)", name):
            return self.send_error(404)
        if name == "retry.mp4":
            if self.server.interrupt:
                self.server.interrupt = False
                return self.send_error(503)
            name = "avc.mp4"
        f = root / name
        if not f.is_file():
            return self.send_error(404)
        size = f.stat().st_size
        bounds = self.headers.get("Range")
        start, end = 0, size-1
        if bounds:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", bounds)
            if not match:
                return self.send_error(416)
            start = int(match[1])
            end = min(end, int(match[2] or end))
            if start > end:
                return self.send_error(416)
        self.send_response(206 if bounds else 200)
        if bounds:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end-start+1))
        self.send_header("Content-Type", {".mp4":"video/mp4", ".mkv":"video/x-matroska",
                       ".mpd":"application/dash+xml",".m4s":"video/mp4",".ts":"video/mp2t",".m3u8":"application/x-mpegURL"}[f.suffix])
        self.end_headers()
        with f.open("rb") as data, contextlib.suppress(BrokenPipeError, ConnectionResetError):
            data.seek(start)
            while data.tell() <= end:
                part = data.read(min(65536, end-data.tell()+1))
                if not part:
                    break
                self.wfile.write(part)


def adb(*cmd):
    return subprocess.check_output([args.adb, "-s", args.serial, *cmd],
                                   encoding="utf-8", timeout=25).strip()


def key(button):
    if "io.shelf.tv.benchmark/" not in adb("shell","dumpsys window | grep mCurrentFocus"):
        raise RuntimeError("Shelf lost focus. No remote key sent.")
    adb("shell","input","keyevent","KEYCODE_"+button)


def messages():
    return adb("logcat","-d","-v","raw","-T",since,"ShelfTest:I","*:S")


def wait_for(pattern, timeout=10):
    end = time.monotonic()+timeout
    while time.monotonic()<end:
        log = messages()
        if re.search(pattern, log):
            return log
        if "in-app error" in log:
            break
        time.sleep(.18)
    raise RuntimeError(f"Missing {pattern}\n{messages()}")


def test(clip):
    global since
    since = adb("shell","date +%m-%d\\ %H:%M:%S.%3N")
    server.interrupt = True
    launch = adb("shell","am","start","-W","-n",component,"-a","android.intent.action.VIEW",
                 "-d",f"http://127.0.0.1:{port}/{clip}","--ez","probe","true")
    print(clip, re.findall("TotalTime: [0-9]+",launch), flush=True)
    if clip == "missing.mp4":
        wait_for("in-app error",16)
        key("BACK")
        print("Handled unavailable source in Shelf",flush=True)
        return
    wait_for("firstMs=",18)
    wait_for("audio advancing|rendered=.*audio=true")
    if clip.endswith(".mkv"):
        wait_for("captions rendered")
    if args.quick:
        time.sleep(.65)
        log = messages()
        assert "in-app error" not in log and ("audio advancing" in log or "audio=true" in log), log
        print(log,flush=True)
        starts.append(int(re.search(r"firstMs=(\d+)",log)[1]))
        return
    if clip == "dual.mkv":
        key("DPAD_DOWN")
        time.sleep(.4)
        key("DPAD_DOWN")
        key("DPAD_CENTER")
        wait_for("track type=1")
        wait_for(r"audio=ffmpeg[^ ]+-truehd")
        key("DPAD_UP")
        time.sleep(.4)
        key("DPAD_UP")
        key("DPAD_CENTER")
        wait_for("subtitles off")
    key("MEDIA_PAUSE")
    wait_for("play=false")
    key("DPAD_RIGHT")
    out = wait_for("seekMs=")
    pos = int(re.search(r"seekMs=\d+ position=(\d+)",out)[1])
    assert 14500 <= pos < 30000, pos
    key("MEDIA_PLAY")
    wait_for("play=true")
    time.sleep(.5)
    key("DPAD_LEFT")
    wait_for(r"(?s)seekMs=.*seekMs=")
    time.sleep(.65)
    if clip == "avc.mkv":
        mem = adb("shell","dumpsys meminfo io.shelf.tv.benchmark")
        print("PSS KiB",re.findall(r"TOTAL PSS:\s*(\d+)",mem), flush=True)
    key("BACK")
    log = wait_for("stop pos=")
    print(log,flush=True)
    assert "in-app error" not in log and "audio=true" in log
    starts.append(int(re.search(r"firstMs=(\d+)",log)[1]))
    seeks.extend(map(int,re.findall(r"seekMs=(\d+)",log)))


if __name__ == "__main__":
    if not (root / "avc.mp4").exists():
        raise RuntimeError("Run tools/fixtures.sh first")
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),FixtureHandler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        port = int(adb("reverse","tcp:0",f"tcp:{server.server_port}"))
        try:
            for name in args.clips or ["avc.mp4","avc.mkv","ac3.mkv","eac3.mkv","truehd.mkv",
                                       "hevc.mkv","dual.mkv","hls.m3u8","retry.mp4","missing.mp4"]:
                starts, seeks = [], []
                for i in range(args.runs):
                    test(name)
                    time.sleep(.55)
                if starts:
                    print(name, "median first and seek (ms)",statistics.median(starts),statistics.median(seeks) if seeks else None,flush=True)
            if args.quick and "io.shelf.tv.benchmark/" in adb("shell","dumpsys window | grep mCurrentFocus"):
                key("BACK")
        finally:
            adb("reverse","--remove",f"tcp:{port}")
