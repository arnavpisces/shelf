"""Measure Shelf plus its helpers. The private seed runs separately."""
import ctypes as ct
import json
import os
from pathlib import Path
import statistics
import subprocess as sp
import sys
import tempfile
import time
import urllib.request

root = Path('.build/idle').resolve()
lib = ct.CDLL('/usr/lib/libproc.dylib')


def footprint(pid):
    # RUSAGE_INFO_V2 starts with a 16-byte UUID and eight 64-bit counters
    # through ri_phys_footprint. Use extra space for all remaining fields.
    info = (ct.c_uint64 * 32)()
    if lib.proc_pid_rusage(pid, 2, ct.byref(info)) != 0:
        raise RuntimeError(f'No memory sample for {pid}')
    return info[9] / 2**20


def run(seed, peer, stream, directory):
    env = dict(os.environ, IDLE_PORT=str(peer), IDLE_HASH=stream['infoHash'])
    values = {}
    log = Path(directory) / 'launch.log'
    cmd = ['open', '-g', '-n', '-W', '--stdout', log]
    for key, value in env.items():
        if key.startswith('IDLE_'):
            cmd.extend(['--env', f'{key}={value}'])
    cmd.append(root / "Idle.app")
    log.write_text('')
    with sp.Popen(cmd) as app, log.open() as output:
        pid = None
        partial = ""
        while True:
            line = output.readline()
            if not line:
                if app.poll() is not None:
                    break
                time.sleep(0.005)
                continue
            # The Swift process can flush a print between arguments.
            line = partial + line
            if not line.endswith("\n"):
                partial = line
                continue
            partial = ""
            fields = line.strip().split()
            if not fields:
                continue
            if fields[0] == 'pid':
                pid = int(fields[1])
                print('Allocator', fields[2], flush=True)
            elif fields[0] == 'measure':
                children = sp.run(['pgrep', '-P', str(pid)], capture_output=True, text=True).stdout.split()
                main = footprint(pid)
                other = sum(footprint(int(p)) for p in children)
                values[fields[1]] = round(main + other, 2)
                if fields[1] == 'idle':
                    print('idle app / helper', round(main, 2), round(other, 2), flush=True)
                    if children:
                        raise RuntimeError('Helper still running')
                    if env.get('IDLE_OFFLINE') and seed.poll() is None:
                        seed.stdin.close()
                        seed.wait(timeout=5)
            elif fields[0] in ('startup', 'short', 'wake'):
                values[fields[0]] = int(fields[1])
            else:
                print(line.strip(), flush=True)
    if app.returncode or not {'closed', 'idle', 'startup', 'short'}.issubset(values):
        raise RuntimeError('Check failed')
    return values


clip = sys.argv[2] if len(sys.argv) > 2 else '.build/check.mp4'
count = int(sys.argv[1]) if len(sys.argv) > 1 else 5
if os.getenv('IDLE_OFFLINE') and count:
    sys.exit('Use zero runs for the single offline check')
with sp.Popen([root / 'seed', clip], stdout=sp.PIPE, stdin=sp.PIPE, text=True) as seed:
    port, peer = map(int, seed.stdout.readline().split())
    with urllib.request.urlopen(f'http://127.0.0.1:{port}/stream/series/tt0000001:2:3.json') as resp:
        stream = json.load(resp)['streams'][0]
    results = []
    for i in range(count + 1):
        with tempfile.TemporaryDirectory() as directory:
            result = run(seed, peer, stream, directory)
        print(i, result, flush=True)
        if i:
            results.append(result)
    if results:
        print('medians', {k: statistics.median(r[k] for r in results) for k in results[0]})
