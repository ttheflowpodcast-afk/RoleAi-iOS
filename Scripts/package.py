"""Build a deterministic Appwright ZIP with a strict source allowlist."""
from pathlib import Path
import hashlib
import json
import zipfile

root = Path(__file__).resolve().parents[1]
app = root / "RoleAi"
project = json.loads((app / "project.json").read_text())
order = project["fileOrder"]
if sorted(order) != sorted(p.name for p in app.glob("*.swift")):
    raise ValueError("fileOrder must include every Swift file exactly once")
if project["formatVersion"] != 2 or project["build"]["swiftMode"] != 6:
    raise ValueError("Unexpected Appwright configuration")
dest = root / "Downloads" / "RoleAi-Appwright.zip"
dest.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(dest, "w") as archive:
    for name in ["project.json"] + order:
        path = app / name
        if path.is_symlink():
            raise ValueError(name)
        entry = zipfile.ZipInfo("RoleAi/" + name)
        entry.create_system = 3
        entry.external_attr = 0o100644 << 16
        archive.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
with zipfile.ZipFile(dest) as archive:
    if archive.testzip() or len(archive.namelist()) != len(order) + 1:
        raise ValueError("Invalid archive")
print(dest.name, len(order), "Swift files", hashlib.sha256(dest.read_bytes()).hexdigest())
