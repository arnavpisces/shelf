"""Drive the benchmark APK with a private two-peer source over adb reverse."""
import contextlib
import re
import subprocess
import time
import device_test as tv

with contextlib.ExitStack() as cleanup:
    helper = tv.root.parent / "tvfixture"
    subprocess.run(["go","build","-o",helper,"./cmd/tvfixture"],
                   cwd=tv.root.parents[2] / "Engine",check=True)
    seed = cleanup.enter_context(subprocess.Popen([helper,tv.root/"avc.mkv"],
                                stdout=subprocess.PIPE,stdin=subprocess.PIPE,text=True))
    api, peer = seed.stdout.readline().strip().split()
    def reverse(host):
        port = host
        tv.adb("reverse","--no-rebind",f"tcp:{port}",f"tcp:{host}")
        cleanup.callback(tv.adb,"reverse","--remove",f"tcp:{port}")
        return port
    server, port = reverse(api), reverse(peer)
    tv.since = tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
    tv.adb("shell","am","start","-W","-n",tv.component,"-a","io.shelf.tv.FIXTURE",
           "--ei","api",server,"--ei","port",port)
    tv.wait_for("fixture ready",16)
    time.sleep(.6)
    assert "firstMs=" not in tv.messages()
    start = time.monotonic()
    tv.key("DPAD_CENTER")
    tv.wait_for("firstMs=",35)
    print("Remote to first frame, including adb and polling",round((time.monotonic()-start)*1000),"ms",flush=True)
    tv.wait_for("captions rendered")
    tv.wait_for("audio advancing|rendered=.*audio=true")
    tv.key("MEDIA_PAUSE")
    tv.wait_for("play=false")
    tv.key("DPAD_RIGHT")
    tv.wait_for("seekMs=")
    tv.key("MEDIA_PLAY")
    time.sleep(.7)
    tv.key("DPAD_LEFT")
    tv.wait_for(r"(?s)seekMs=.*seekMs=")
    print([s.strip() for s in tv.adb("shell","dumpsys meminfo io.shelf.tv.benchmark").splitlines() if "TOTAL PSS" in s])
    tv.key("MEDIA_PAUSE")
    tv.key("DPAD_RIGHT")
    tv.wait_for(r"(?s)seekMs=.*seekMs=.*seekMs=")
    tv.key("BACK")
    log = tv.wait_for("stop pos=")
    position = int(re.search(r"stop pos=(\d+)",log)[1])
    assert position > 10000, log
    tv.key("BACK")
    tv.wait_for("recent ready")
    tv.since = tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
    tv.key("DPAD_CENTER")
    log = tv.wait_for("firstMs=",35)
    resumed = int(re.search(r"firstMs=\d+ video=.*? position=(\d+)",log)[1])
    assert abs(resumed-position) < 1500, log
    print("Recently Watched, saved and resumed (ms)",position,resumed,flush=True)
    tv.key("BACK")
    tv.wait_for("recent ready")
