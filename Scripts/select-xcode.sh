#!/usr/bin/env bash
set -euo pipefail
# Use the newest stable release installed on this hosted runner.
developer="$(python3 - <<'PY'
import pathlib, plistlib, re
candidates = []
for app in pathlib.Path("/Applications").glob("Xcode*.app"):
    path = app.resolve()
    if not re.fullmatch(r"Xcode(?:_[0-9.]+)?\.app", path.name):
        continue
    with (path / "Contents/Info.plist").open("rb") as info:
        version = plistlib.load(info)["CFBundleShortVersionString"]
    if re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", version):
        candidates.append((tuple(map(int,version.split("."))), str(path / "Contents/Developer")))
if not candidates or max(candidates)[0][0] < 26:
    raise SystemExit("A stable Xcode 26 or later is required")
print(max(candidates)[1])
PY
)"
sudo xcode-select --switch "$developer"
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
# Resolve the generated local Swift package before Xcode enumerates the schemes.
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then bash Scripts/ffmpeg.sh; fi
