"""Reproduce a bad integer in an MKV cluster after a forward seek over ADB."""
import http.server
import threading
import time
import device_test as tv

class Ranges(tv.FixtureHandler):
    def send_response(self, code, message=None):
        super().send_response(code, message)
        if code not in (200,206):
            return
        start = int(self.headers.get("Range","bytes=0-").split("=")[1].split("-")[0])
        if not start:
            return
        self.server.offsets.append(start)
        with (tv.root / "avc.mkv").open("rb") as media:
            media.seek(start)
            if media.read(4) != b"\x1f\x43\xb6\x75":
                return
        if self.server.target is None:
            self.server.target = start
        if start == self.server.target and (self.server.sticky or not self.server.injected):
            self.server.injected += 1
            self.damage = True

    def end_headers(self):
        super().end_headers()
        if getattr(self,"damage",False):
            write = self.wfile.write
            def first(block):
                self.wfile.write = write
                # A valid cluster header followed by a Timestamp element whose
                # encoded integer size is 132879978, well beyond the EBML limit.
                return write(block[:7]+b"\xe7"+(0x10000000+132879978).to_bytes(4,"big")+block[12:])
            self.wfile.write = first

with http.server.ThreadingHTTPServer(("127.0.0.1",0),Ranges) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    port = tv.adb("reverse","tcp:0",f"tcp:{server.server_port}")
    try:
        for mode in ("transient","sticky"):
            server.offsets,server.target,server.injected,server.sticky=[],None,0,mode=="sticky"
            tv.since=tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
            tv.adb("shell","am","start","-W","-n",tv.component,"-a","android.intent.action.VIEW",
                   "-d",f"http://127.0.0.1:{port}/avc.mkv","--ez","probe","true")
            tv.wait_for("firstMs=",18)
            tv.key("MEDIA_PAUSE")
            tv.wait_for("play=false")
            tv.adb("shell","input keyevent 22 22")
            try:
                tv.wait_for("mkv retry range",18)
                if server.sticky:
                    tv.wait_for("mkv skip cluster")
                tv.wait_for(r"(?s)mkv .*seekMs=\d+ position=3\d{4}",18)
                tv.key("MEDIA_PLAY")
                tv.wait_for("play=true")
                time.sleep(1)
                tv.key("DPAD_LEFT")
                log=tv.wait_for(r"(?s)seekMs=.*seekMs=",15)
                assert server.injected == (2 if server.sticky else 1) and "in-app error" not in log
                assert ("mkv skip cluster" in log) == server.sticky and "stop pos=" not in log
                print(log,flush=True)
            finally:
                print(mode,server.injected,"damaged reads, ranges",server.offsets,flush=True)
            tv.key("BACK")
    finally:
        tv.adb("reverse","--remove",f"tcp:{port}")
