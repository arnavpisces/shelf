"""Check automatic captions on the TV. Pass live to also query the public Sintel listing."""
import http.server
import json
import threading
import device_test as tv


class Captions(tv.FixtureHandler):
    def do_GET(self):
        if self.path == "/subtitles/series/tt0000001:2:3.json":
            def row(name, **kw):
                return {"lang":"eng","url":"https://subs5.strem.io/en/download/"+name, **kw}
            data = json.dumps({"subtitles":[row("wrong",episode=4), row("labels",subtitleFileName="forced"),
                               row("alternate"), row("best",season=2,episode=3,releaseGroup="Demo")]}).encode()
        elif self.path.startswith("/en/download/"):
            self.server.requested.append(self.path.split("/")[-1])
            data = b"1\n00:00:00,000 --> 00:00:12,000\nA clear view.\n\n2\n00:00:14,000 --> 00:00:40,000\nAfter the jump.\n"
        else:
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def play(clip, mode="series"):
    tv.since = tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
    tv.adb("shell","am","start","-W","-n",tv.component,"-a","android.intent.action.VIEW",
           "-d",f"http://127.0.0.1:{port}/{clip}","--ez","probe","true","--es","captionTest",mode)
    tv.wait_for("firstMs=",18)


with http.server.ThreadingHTTPServer(("127.0.0.1",0),Captions) as server:
    server.requested = []
    threading.Thread(target=server.serve_forever,daemon=True).start()
    port = tv.adb("reverse","tcp:0",f"tcp:{server.server_port}")
    try:
        play("avc.mp4")
        tv.wait_for("online cues rendered")
        tv.key("MEDIA_PAUSE")
        tv.wait_for("play=false")
        assert server.requested == ["best"]
        tv.key("DPAD_UP")
        tv.key("DPAD_DOWN")
        tv.key("DPAD_CENTER")
        tv.wait_for("online loaded index=1 count=2")
        assert server.requested == ["best","alternate"]
        tv.key("DPAD_RIGHT")
        tv.wait_for("seekMs=")
        tv.key("DPAD_UP")
        for _ in range(3):
            tv.key("DPAD_UP")
        for direction, size in [("LEFT","SMALL"), ("RIGHT","MEDIUM"), ("RIGHT","LARGE")]:
            tv.key("DPAD_"+direction)
            tv.key("DPAD_CENTER")
            tv.wait_for("caption size="+size)
        tv.key("BACK")
        tv.key("DPAD_UP")
        tv.key("DPAD_UP")
        tv.key("DPAD_CENTER")
        log = tv.wait_for("subtitles off")
        assert log.count("\nfirstMs=") == 1 and log.count("online cues rendered") >= 3, log
        print(log,flush=True)
        tv.key("BACK")
        play("avc.mkv")
        log = tv.wait_for("captions rendered")
        assert "embedded preferred" in log and "online lookup" not in log and "caption size=LARGE" in log, log
        print(log,flush=True)
        tv.key("BACK")
        if "live" in tv.args.clips:
            play("avc.mp4","movie")
            print(tv.wait_for("online loaded",25))
            tv.key("BACK")
    finally:
        tv.adb("reverse","--remove",f"tcp:{port}")
