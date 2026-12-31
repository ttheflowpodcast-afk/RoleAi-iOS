#!/bin/bash
set -euo pipefail
test "$(uname -m)" = arm64
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O -swift-version 6 -strict-concurrency=complete -target "$(uname -m)-apple-macosx15.0" Sources/Domain/*.swift Sources/Models/*.swift Tests/Inference.swift -o "$work/speech"
cp Sources/Catalog.json "$work/"
voice=$(say -v '?' | awk '/en_US/ && !v {v=$1} END {print v}')
if [[ -n "$voice" ]] && say -v "$voice" -o "$work/fixture.aiff" "Good morning. I will meet you at the train station tomorrow."; then
  echo "Speech fixture rendered using $voice"
else
  say -o "$work/fixture.aiff" "Good morning. I will meet you at the train station tomorrow."
fi
afconvert -f WAVE -d LEI16@16000 -c 1 "$work/fixture.aiff" "$work/Speech.wav"
python3 - "$work" <<'PY'
import subprocess, pathlib, sys, hashlib, json, concurrent.futures
root = pathlib.Path(sys.argv[1])
files = json.load(open(root/"Catalog.json"))["files"]
def download(x):
    url="https://github.com/ttheflowpodcast-afk/RoleAi-iOS/releases/download/resona-next-whisper-v1/"+x["sha256"]+".bin"
    path = (root/x["path"]).resolve()
    assert root.resolve() in path.parents
    path.parent.mkdir(exist_ok=True,parents=True)
    subprocess.run(["curl","-fsSL","--max-time","240","--retry","3",url,"-o",str(path)],check=True)
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda:stream.read(1048576),b''): h.update(block)
    assert h.hexdigest()==x["sha256"] and path.stat().st_size == x["size"]
with concurrent.futures.ThreadPoolExecutor(4) as pool: list(pool.map(download,files))
print("Verified all",len(files),"compiled bundle files from GitHub")
PY
env NSUnbufferedIO=YES "$work/speech" "$work"
