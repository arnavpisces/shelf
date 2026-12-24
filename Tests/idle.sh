#!/bin/bash
# Run after ./test.sh --play. Launch with python3 Tests/idle.py.
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/idle
app=$out/Idle.app/Contents
mkdir -p "$app"/{MacOS,Resources}
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string org.example.ShelfIdleTest "$app/Info.plist"
plutil -replace CFBundleExecutable -string Idle "$app/Info.plist"
plutil -replace CFBundleName -string Idle "$app/Info.plist"
cp web/assets/InstrumentSerif-Regular.ttf "$app/Resources/"
# Force the test binary to use one private peer, even for prewarmed clients.
python3 - <<'PY'
from pathlib import Path
import json
p=Path('Engine/main.go')
source = p.read_text()
if source.count('if offline {') != 1 or source.count('hash, e := hex.DecodeString(s.InfoHash)') != 1:
    raise SystemExit('Cannot set up a private peer with this engine')
s = source.replace('if offline {', 'if true {').replace('hash, e := hex.DecodeString(s.InfoHash)','''if _, err := fmt.Sscan(os.Getenv("IDLE_PORT"), &fixture); err != nil || fixture < 1 { panic("no test peer") }
    hash, e := hex.DecodeString(s.InfoHash)''')
out=Path(".build/idle")
(out/'private.go').write_text(s)
(out/'overlay.json').write_text(json.dumps({'Replace':{str(p.resolve()):str((out/'private.go').resolve())}}))
PY
(cd Engine && go build -o ../$out/seed ./cmd/tvfixture && go build -overlay ../$out/overlay.json -o ../$app/MacOS/shelf-engine .)
flags=(-Xcc -DSHELF_TEST -D CAPTURE -D SHELF_TEST -D DEEP_SLEEP -Osize -whole-module-optimization)
SHELF_TEST=1 Tools/compile.sh "$app" Idle "${flags[@]}" Sources/*.swift Tests/IdleCheck.swift
codesign --force --deep -s - "$out/Idle.app"
