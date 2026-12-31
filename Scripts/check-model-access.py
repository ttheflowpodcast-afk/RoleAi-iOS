"""Keep application model construction and compilation on the guarded path."""
import pathlib
import re
import sys

pattern = re.compile(
    r"\b(?:MLModel|MLModelAsset)\s*(?:\(|\.\s*(?:init|load|compileModel)\s*\()"
)
failed = False
for path in sorted(pathlib.Path("Resona").rglob("*.swift")):
    if path == pathlib.Path("Resona/LocalModelStore.swift"):
        continue
    code = path.read_text(encoding="utf-8")
    for call in pattern.finditer(code):
        line = code.count("\n", 0, call.start()) + 1
        print(f"{path}:{line}: use LocalModelStore for Core ML model access")
        failed = True
if failed:
    sys.exit(1)
print("Model access boundary passed")
