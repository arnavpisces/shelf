"""Drive the benchmark APK with a private two-peer source over adb reverse."""
import contextlib
import re
import socket
import socketserver
import subprocess
import threading
import time
import device_test as tv

# In stall mode, let metadata through, then hold the first piece until
# the player detects the stall. Both ends of the relay are loopback-only.
release = threading.Event()


def check_episode_picker(episode, reopen=False):
    # The previous key was Back from playback. One OK must now request
    # sources for this exact episode, without starting the stream.
    tv.since = tv.adb("shell", r"date +%m-%d\ %H:%M:%S.%3N")
    tv.key("DPAD_CENTER")
    result = tv.wait_for("sources ready=tt0000001:" + episode)
    assert "recent ready" not in result and "firstMs=" not in result, result
    print("Back focused episode", episode, flush=True)
    if reopen:
        tv.key("DPAD_CENTER")
        tv.wait_for("firstMs=", 35)
    else:
        tv.key("BACK")  # sources to episodes


class DelayedSeed(socketserver.BaseRequestHandler):
    def handle(self):
        def copy(src, dest, delay=False):
            sent = 0
            with contextlib.suppress(OSError):
                while data := src.recv(16384):
                    if delay and sent >= 32768 and not release.wait(35):
                        return
                    dest.sendall(data)
                    sent += len(data)
                dest.shutdown(socket.SHUT_WR)

        with socket.create_connection(("127.0.0.1", int(peer))) as seed_socket:
            threading.Thread(target=copy, args=(self.request, seed_socket), daemon=True).start()
            copy(seed_socket, self.request, True)


stall = tv.args.clips == ["stall"]
with contextlib.ExitStack() as cleanup:
    helper = tv.root.parent / "tvfixture"
    subprocess.run(["go","build","-o",helper,"./cmd/tvfixture"],
                   cwd=tv.root.parents[2] / "Engine",check=True)
    seed = cleanup.enter_context(subprocess.Popen([helper,tv.root/("hevc.mkv" if stall else "avc.mkv")],
                                stdout=subprocess.PIPE,stdin=subprocess.PIPE,text=True))
    api, peer = seed.stdout.readline().strip().split()
    def reverse(host):
        port = host
        tv.adb("reverse","--no-rebind",f"tcp:{port}",f"tcp:{host}")
        cleanup.callback(tv.adb,"reverse","--remove",f"tcp:{port}")
        return port
    endpoint = peer
    if stall:
        relay = cleanup.enter_context(socketserver.ThreadingTCPServer(("127.0.0.1", 0), DelayedSeed))
        relay.daemon_threads = True
        threading.Thread(target=relay.serve_forever, daemon=True).start()
        cleanup.callback(relay.shutdown)
        cleanup.callback(release.set)
        endpoint = str(relay.server_address[1])
    server, port = reverse(api), reverse(endpoint)
    tv.since = tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
    tv.adb("shell","am","start","-W","-n",tv.component,"-a","io.shelf.tv.FIXTURE",
           "--ei","api",server,"--ei","port",port)
    tv.wait_for("fixture ready",16)
    time.sleep(.6)
    assert "firstMs=" not in tv.messages()
    start = time.monotonic()
    tv.key("DPAD_CENTER")
    if stall:
        log = tv.wait_for("buffer retry position=0", 35)
        assert "firstMs=" not in log and "transfer stats available" in log, log
        release.set()
        log = tv.wait_for("firstMs=", 18)
        assert log.count("buffer retry position=") == 1, log
        print("Private peer delivered video after one automatic retry", flush=True)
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
    check_episode_picker("2:3")
    tv.key("BACK")  # episodes to home
    tv.wait_for("recent ready")
    tv.since = tv.adb("shell",r"date +%m-%d\ %H:%M:%S.%3N")
    tv.key("DPAD_CENTER")
    log = tv.wait_for("firstMs=",35)
    resumed = int(re.search(r"firstMs=\d+ video=.*? position=(\d+)",log)[1])
    assert abs(resumed-position) < 1500, log
    print("Recently Watched, saved and resumed (ms)",position,resumed,flush=True)
    tv.wait_for("next available=tt0000001:2:4")
    tv.key("BACK")
    tv.wait_for("stop pos=")
    check_episode_picker("2:3")
    tv.key("BACK")
    tv.wait_for("recent ready")
    if tv.args.clips == ["next"]:
        tv.since = tv.adb("shell", r"date +%m-%d\ %H:%M:%S.%3N")
        tv.key("DPAD_CENTER")
        tv.wait_for("firstMs=",35)
        tv.wait_for("next available=tt0000001:2:4")
        tv.key("DPAD_CENTER")
        tv.wait_for("play=false")
        tv.key("DPAD_CENTER")
        tv.wait_for("play=true")
        for destination, following, key in [
            ("2:4", "tt0000001:3:1", "hold"),
            ("3:1", "none", "MEDIA_NEXT"),
        ]:
            tv.since = tv.adb("shell", r"date +%m-%d\ %H:%M:%S.%3N")
            if key == "hold":
                if "io.shelf.tv.benchmark/" not in tv.adb("shell","dumpsys window | grep mCurrentFocus"):
                    raise RuntimeError("Shelf lost focus")
                tv.adb("shell","input","keyevent","--longpress","KEYCODE_DPAD_CENTER")
            else:
                tv.key(key)
            tv.wait_for("sources ready=tt0000001:"+destination)
            time.sleep(.8)
            log = tv.messages()
            # The previous video may still report frame counts while the key
            # travels over ADB. Only frames after it stops indicate autoplay.
            old, stopped, after = log.partition("stop pos=")
            assert stopped and "play=false" not in old and "firstMs=" not in after, log
            assert "sources ready=tt0000001:"+destination in after, log
            tv.since = tv.adb("shell", r"date +%m-%d\ %H:%M:%S.%3N")
            tv.key("DPAD_CENTER")
            tv.wait_for("firstMs=",35)
            tv.wait_for("next available="+following)
            print("Picked source for", destination, "next", following, flush=True)
            if destination == "2:4":
                tv.key("BACK")
                tv.wait_for("stop pos=")
                check_episode_picker(destination, reopen=True)
                tv.wait_for("next available="+following)
        tv.key("MEDIA_NEXT")
        time.sleep(.6)
        assert "sources ready=" not in tv.messages().split("next available=none")[-1]
        tv.key("BACK")
        tv.wait_for("stop pos=")
        check_episode_picker("3:1")
        tv.key("BACK")
        tv.wait_for("recent ready")
