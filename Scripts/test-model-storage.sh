#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
swiftc -O -swift-version 6 -strict-concurrency=complete -target "$(uname -m)-apple-macosx15.0" \
  Resona/{AudioReadPlan,StorageBudget,ModelStorageTrace,IdleModelPool,LocalModelStore}.swift \
  Resona/Dubbing/{DubDocument,DubRecognition,DubRun,DubModelGate}.swift \
  Tests/CoreMLStorageCheck.swift -o "$folder/check"
python3 - "$folder" <<'PY'
import hashlib, pathlib, re, subprocess, sys
root = pathlib.Path(sys.argv[1]) / 'SpeechModels'
text = pathlib.Path('Resona/Dubbing/DubCatalog.swift').read_text().split('private static let whisperFiles:', 1)[1].split('private static let omniFiles:', 1)[0]
entries = re.findall(r'path: "([^"]+\.mlmodelc/[^"]+)", bytes: (\d+), sha: "([a-f0-9]+)", remote: "([^"]+)"', text)
assert len(entries) == 17
for name, size, sha, url in sorted(entries, key=lambda e: int(e[1])):
    assert url.startswith("https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/")
    target = (root / name).resolve()
    assert root.resolve() in target.parents
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["curl", "-fsSL", "--retry", "2", "--max-time", "180", "-o", str(target), url], check=True)
    digest = hashlib.sha256()
    with target.open("rb") as file:
        for block in iter(lambda: file.read(1048576), b""):
            digest.update(block)
    if target.stat().st_size != int(size) or digest.hexdigest() != sha:
        raise SystemExit("Model integrity mismatch: " + name)
print("StorageProbe verified all 17 pinned files")
PY
env NSUnbufferedIO=YES "$folder/check" "$folder"
env NSUnbufferedIO=YES "$folder/check" "$folder" --relaunch
