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


timebase = (ct.c_uint32 * 2)()
ct.CDLL(None).mach_timebase_info(ct.byref(timebase))
seconds_per_tick = timebase[0] / timebase[1] / 1e9


def usage(pid):
    # RUSAGE_INFO_V2 starts with a 16-byte UUID and eight 64-bit counters
    # through ri_phys_footprint. Use extra space for all remaining fields.
    info = (ct.c_uint64 * 32)()
    if lib.proc_pid_rusage(pid, 2, ct.byref(info)) != 0:
        raise RuntimeError(f'No memory sample for {pid}')
    return info[9] / 2**20, (info[2] + info[3]) * seconds_per_tick


def footprint(pid):
    return usage(pid)[0]


def decoders():
    return set(sp.run(['pgrep','-x','VTDecoderXPCService'], capture_output=True, text=True).stdout.split())


def find_decoder(pid, candidates):
    # Match actual shared video surfaces. Unrelated apps may have their own decoder.
    for p in candidates:
        lines = sp.run(['vmmap', p], capture_output=True, text=True).stdout.splitlines()
        if any('IOSurface' in x and f'Idle[{pid}]' in x for x in lines):
            return int(p)
    raise RuntimeError('No shared VideoToolbox surface for the test window')


def run(seed, peer, stream, directory):
    env = dict(os.environ, IDLE_PORT=str(peer), IDLE_HASH=stream['infoHash'])
    values = {}
    # vmmap can stall a decoder, so track only the unique new process here.
    previous = decoders() if 'IDLE_ACTIVE' in env else set()
    decoder = None
    seeks = []
    log = Path(directory) / 'launch.log'
    cmd = ['open', '-g', '-n', '-W', '--stdout', log]
    for key, value in env.items():
        if key.startswith('IDLE_'):
            cmd.extend(['--env', f'{key}={value}'])
    cmd.append(root / os.getenv("IDLE_APP", "Idle.app"))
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
                if fields[1] in ('active', 'steady'):
                    if not decoder:
                        new = decoders() - previous
                        if len(new) != 1:
                            raise RuntimeError('Expected one new decoder, retry without starting other videos')
                        decoder = int(new.pop())
                    video = footprint(decoder)
                    now = time.monotonic()
                    cpu = sum(usage(int(p))[1] for p in [pid, decoder, *children])
                    if fields[1] == 'active':
                        initial_time, initial_cpu = now, cpu
                    else:
                        values['cpu'] = round(100*(cpu - initial_cpu)/(now - initial_time), 1)
                    print('footprints', round(main,2), round(other,2), round(video,2), flush=True)
                    values[fields[1]] = round(main + other + video, 2)
                if fields[1] == 'idle':
                    print('idle app / helper', round(main, 2), round(other, 2), flush=True)
                    if children:
                        raise RuntimeError('Helper still running')
                    if env.get('IDLE_OFFLINE') and seed.poll() is None:
                        seed.stdin.close()
                        seed.wait(timeout=5)
            elif fields[0] == 'verify':
                find_decoder(pid, [str(decoder)])
            elif fields[0] == 'seek':
                seeks.append(int(fields[1]))
                print(line.strip(),flush=True)
            elif fields[0] == 'fps':
                values['fps'] = round(float(fields[1]),2)
                print(line.strip(),flush=True)
            elif fields[0] in ('startup', 'short', 'wake'):
                values[fields[0]] = int(fields[1])
            else:
                print(line.strip(), flush=True)
    if seeks:
        values['seek'] = statistics.median(seeks)
    stages = {'active','steady','seek','fps'} if 'IDLE_ACTIVE' in env else {'idle'}
    if app.returncode or not (stages | {'closed', 'startup', 'short'}).issubset(values):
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
