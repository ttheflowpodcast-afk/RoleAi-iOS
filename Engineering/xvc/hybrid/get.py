"""Fetch only the pinned upstream sources for the two optional exports."""
import hashlib
from pathlib import Path
import requests

GT = "https://raw.githubusercontent.com/Xiaobin-Rong/gtcrn/502ebfab64da7c4a9af78dcb9c6ceef1ebb01c73/"
SB = "https://huggingface.co/speechbrain/spkrec-ecapa-voxceleb/resolve/0f99f2d0ebe89ac095bcc5903c4dd8f72b367286/"

def fetch(url, path, sha):
    data = requests.get(url, timeout=180)
    data.raise_for_status()
    if hashlib.sha256(data.content).hexdigest() != sha:
        raise ValueError(path)
    Path(path).write_bytes(data.content)

Path("gt").mkdir(exist_ok=True)
fetch(GT+"stream/gtcrn.py", "gt/gtcrn.py", "20bf0610702506fa45cd543454b84bbeb862d73c7c20a3f8d820fdc04da6099b")
fetch(GT+"stream/onnx_models/model_trained_on_dns3.tar", "gt/model_trained_on_dns3.tar", "250fa2820ea9947704a62dda8e642ba773a067719c5e4294ad95aeab23f06442")
fetch(SB+"embedding_model.ckpt", "embedding_model.ckpt", "0575cb64845e6b9a10db9bcb74d5ac32b326b8dc90352671d345e2ee3d0126a2")
