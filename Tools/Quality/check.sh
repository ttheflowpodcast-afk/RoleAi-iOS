#!/bin/bash
set -euo pipefail
test "${RUNNER_ENVIRONMENT:-}" = github-hosted
test "$(uname -m)" = arm64
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 6 -strict-concurrency=complete -O -target arm64-apple-macosx26.0 \
  Sources/Domain/*.swift Sources/Models/*.swift Sources/Studio/{Library,Dubbing}.swift \
  Tools/Quality/SpeechToDub.swift -o "$work/DubCheck"
cp Sources/Catalog.json "$work/"
python3 - "$work" <<'PY'
import pathlib,subprocess,sys
folder=pathlib.Path(sys.argv[1])
voices = subprocess.check_output(["say","-v","?"],text=True).splitlines()
for code,phrase in [
    ("ar","أنا أحب القهوة. أشرب القهوة كل صباح."),
    ("es","Me gusta el café. Bebo café todas las mañanas."),
    ("fr","J'aime le café. Je bois du café tous les matins."),
    ("de","Ich liebe Kaffee. Ich trinke jeden Morgen Kaffee."),
    ("it","Mi piace il caffè. Bevo il caffè ogni mattina.")]:
    for voice in voices:
        head = voice.partition("#")[0].strip().rsplit(None,1)
        if len(head)!=2 or not head[1].startswith(code+"_"): continue
        print("Synthetic test language",code,"and voice",head[0],flush=True)
        path=folder/"Test.aiff"
        if subprocess.run(["say","-v",head[0],"-o",str(path),phrase]).returncode==0 and path.stat().st_size>10000:
            (folder/"language").write_text(code)
            sys.exit(0)
raise SystemExit("No installed multilingual system speech fixture voice")
PY
afconvert -f WAVE -d LEI16@44100 -c 1 "$work/Test.aiff" "$work/Example.wav"
env NSUnbufferedIO=YES "$work/DubCheck" "$work" "$(cat "$work/language")"
