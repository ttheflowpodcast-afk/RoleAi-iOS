"""Check a published model ZIP against RoleAi's pinned Swift catalogs."""
import argparse
import hashlib
import re
import zipfile
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "Resona"


def read(name):
    return (SOURCE / (name + ".swift")).read_text()


def hashes(name):
    table = read(name).split("static let weights")[0]
    return dict(re.findall(r'"([^"]+)": "([a-f0-9]{64})"', table))


def expected(branch):
    if branch.startswith("classic-v"):
        version = int(branch[-1])
        entries = hashes("ModelFiles")
        if version in (2, 4, 5):
            entries.update(hashes("AdditionalModels"))
        if version in (4, 5):
            entries.update(hashes("StudioModels"))
        if version in (3, 5):
            entries.update({k: v for k, v in hashes("PremiumModels").items()
                            if version == 3 or "Pro" in k})
        if version not in range(1, 6) or len(entries) < 10:
            raise ValueError(branch)
        for key, digest in entries.items():
            if key == "Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin":
                yield [key + f".part{i:02}" for i in range(8)], digest
            else:
                yield [key], digest
    elif branch in ("Speaker", "MeanStep"):
        for key, digest in hashes("LabFiles").items():
            if key.startswith(branch):
                yield [key], digest
    else:
        base = branch.startswith("glm-4-xvc-r1-")
        part = {"roleai-gtcrn-1": 4, "roleai-ecapa-1": 5}.get(branch, int(branch[-1]))
        source = read("XVCFiles" if base else "XVCUpgrade")
        block = source.split("\n        [\n")[part]
        marker = ("XVC1-" if base else "RoleAiH1-") + str(part) + ".txt"
        yield [marker], None
        entries = re.findall(r'(?:Entry|\.init)\("([^"]+)", "([a-f0-9]{64})", \d+, (\d+)\)', block)
        count = ([19, 9, 9, 9, 6] if base else [9, 12, 9, 5, 5])[part-1]
        if len(entries) != count:
            raise ValueError("Unexpected catalog layout")
        for key, digest, parts in entries:
            yield ([key] if parts == "1" else [key + f".segment{i}" for i in range(int(parts))]), digest


def verify(branch, path):
    checks = list(expected(branch))
    if len(checks) < 5:
        raise ValueError("Missing catalog entries")
    with zipfile.ZipFile(path) as archive:
        for keys, digest in checks:
            computed = hashlib.sha256()
            for key in keys:
                names = [n for n in archive.namelist() if n == key or n.endswith("/" + key)]
                if len(names) != 1:
                    raise ValueError(f"Expected one entry for {key}")
                with archive.open(names[0]) as source:
                    while data := source.read(1024 * 1024):
                        computed.update(data)
            if digest and computed.hexdigest() != digest:
                raise ValueError(f"Digest mismatch for {keys[0]}")
    print(f"{branch} passed {len(checks)} checks")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("branch", help="Model branch name, Speaker or MeanStep")
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    verify(args.branch, args.archive)
