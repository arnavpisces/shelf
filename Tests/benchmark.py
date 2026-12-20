"""Run after test.sh --play. Pass paths to local 7+ second H.264/HEVC videos."""
import pathlib
import statistics
import subprocess
import sys

player = ".build/Check.app/Contents/MacOS/Check"
samples = [str(pathlib.Path(p).resolve(strict=True)) for p in sys.argv[1:] or [".build/check.mp4"]]
results = {}
for iteration in range(6):
    for clip in samples:
        run = subprocess.Popen([player,clip],stdout=subprocess.PIPE,text=True)
        values = {}
        for line in run.stdout:
            parts = line.split()
            if not parts:
                continue
            if parts[0] in ("setup-ms","seek-ms","first-render-ms"):
                values.update(zip(parts[::2],map(int,parts[1::2])))
            if parts[0] == "seek-ms":
                values["RSS-MiB"] = round(int(subprocess.check_output(["ps","-p",str(run.pid),"-o","rss="]))/1024,1)
        if run.wait() or "restart-ms" not in values or "seek-ms" not in values:
            raise SystemExit("Playback benchmark failed")
        name = pathlib.Path(clip).name
        print(iteration,name,values,flush=True)
        if iteration:
            for key,value in values.items():
                results.setdefault((name,key),[]).append(value)
for (name,key),values in results.items():
    print(name,key,statistics.median(values),values)
