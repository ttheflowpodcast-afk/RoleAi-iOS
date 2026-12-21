"""Package locally validated exports and pin their digests in a separate Xcode project."""
import argparse
import hashlib
from pathlib import Path
import re
import shutil
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CHUNK = 64 * 1024 * 1024
ENTRY = re.compile(r'(?P<start>(?:Entry|\.init)\("(?P<key>[^"]+)", ")[a-f0-9]{64}", \d+, \d+\)')
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path, help="new directory outside the checkout")
parser.add_argument("--exports", type=Path, default=ROOT / "Engineering/xvc")
parser.add_argument("--hybrid", action="store_true")
parser.add_argument("--addons", action="store_true")
parser.add_argument("--check", action="store_true", help="read and hash only")
args = parser.parse_args()
out = args.output.resolve()
if out.is_relative_to(ROOT) or out.exists():
    parser.error("choose a new directory outside the checkout")
if not args.check:
    out.mkdir(parents=True)
    shutil.copytree(ROOT / "RoleAi", out / "RoleAi")
    shutil.copytree(ROOT / "Resources", out / "Resources")
    shutil.copytree(ROOT / "RoleAi.xcodeproj", out / "RoleAi.xcodeproj", ignore=shutil.ignore_patterns("xcuserdata"))

def process(source, base):
    text = (ROOT / "RoleAi" / source).read_text()
    groups = text.split("\n        [\n")
    assert len(groups) == 6
    for i, block in enumerate(groups[1:], start=1):
        if not base and not (args.hybrid if i <= 3 else args.addons):
            continue
        marker = f"XVC1-{i}" if base else f"RoleAiH1-{i}"
        folder = args.exports / ("out" if base else "hybrid" if i <= 3 else "extra")
        archive = None if args.check else zipfile.ZipFile(out / (marker + ".zip"), "x")
        def pin(match):
            key = match["key"]
            path = folder / key
            if key.startswith("QA/"):
                path = args.exports / "testvectors" / path.name
            size = path.stat().st_size
            if size <= 0:
                raise ValueError(path)
            pieces = (size + CHUNK - 1) // CHUNK
            digest = hashlib.sha256()
            with path.open("rb") as f:
                for part in range(pieces):
                    data = f.read(CHUNK)
                    digest.update(data)
                    if archive:
                        archive.writestr(key if pieces == 1 else f"{key}.segment{part}", data)
            return f'{match["start"]}{digest.hexdigest()}", {size}, {pieces})'
        try:
            if archive:
                archive.writestr(marker + ".txt", marker)
            groups[i], count = ENTRY.subn(pin, block)
            if count != ([19,9,9,9,6] if base else [9,12,9,5,5])[i-1]:
                raise ValueError(f"Review catalog layout for {marker} ({count} entries)")
            print(marker, count, "entries verified")
        finally:
            if archive:
                archive.close()
    if not args.check:
        (out / "RoleAi" / source).write_text("\n        [\n".join(groups))

process("XVCFiles.swift", True)
process("XVCUpgrade.swift", False)
if not args.check:
    print("Open RoleAi.xcodeproj in", out)
