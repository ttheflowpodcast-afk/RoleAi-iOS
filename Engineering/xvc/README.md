# Building X-VC packs

The mobile project contains model interfaces and integrity catalogs. For prebuilt Core ML packs, use the [download guide](../../MODELS.md). The steps below rebuild the graphs from upstream checkpoints. Review the [model terms](../../NOTICE.md) before downloading. Built with glm-4.

## Export and validate

Use a Linux workstation with Python 3.12, Git, curl and several GB of free RAM and storage. Keep the original directory layout. The pinned checkpoint is loaded as the generator. These steps use synthetic QA signals. Do not run downloaded code without reviewing it first.

```bash
cd Engineering/xvc
python3 -m venv .venv
source .venv/bin/activate
set -e
python -m pip install -r requirements.txt
git clone https://github.com/Jerrister/X-VC.git src
git -C src checkout b11679abce9ab381263dafdf18c3478b9e8e8e70
curl -fL --retry 5 -o xvc.pt https://huggingface.co/chenxie95/X-VC/resolve/9e54747d8c4d1ef544b903e2300a4ba040dcc126/xvc.pt
echo "1ba0ca3187d2a6753a1529db18c5490e5cb20c8874dc067b92935ff39cfed687  xvc.pt" | sha256sum -c -
export OMP_NUM_THREADS=2 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=2
python vectors.py
for name in Reference Head Layer{0..7} Codes Adapt Acoustic Fuse Convert Wave; do
  python export.py "$name" || exit 1
done
python checkmil.py
ONEDNN_PRIMITIVE_CACHE_CAPACITY=1 python replay.py
```

The base graph is split into 16 ML Programs. The reference input is 81,920 samples and the source input is 38,400 samples, both mono at 16 kHz. The exported reference contains a 192-value speaker embedding followed by 128 × 257 Mel features. Replay uses PyTorch CPU kernels and cannot verify device execution.

## Optional mixed precision and add-ons

Continue in the same shell. The first two Python scripts below build and verify Hybrid. The remaining scripts fetch, convert and check GTCRN and ECAPA. Skip the relevant steps if you do not need those packs.

```bash
python -m pip install -r hybrid/requirements.txt
export PYTHONPATH="$PWD:$PYTHONPATH"
python hybrid/hybrid.py
python hybrid/mixed.py
python hybrid/get.py
python hybrid/addons.py GTCRN
python hybrid/addons.py ECAPA
python hybrid/verify_addons.py
```

## Prepare the iPhone build

Run from the same directory. Choose a new output folder outside the repository. Add --hybrid and/or --addons to both commands if you completed the corresponding optional exports.

```bash
python ../../Scripts/models.py "$HOME/RoleAi-packs" --check
python ../../Scripts/models.py "$HOME/RoleAi-packs"
```

The script reads the expected layout from the Swift catalogs, hashes your exports, splits large weights into 64 MiB pieces, and updates only the copied project. An independent export can change package IDs and digests. Use the matching ZIP from the output folder's Downloads directory in Appwright. Import XVC1-1.zip through XVC1-5.zip inside RoleAi. Optional RoleAiH1 archives 1–3 provide Hybrid, 4 provides GTCRN and 5 provides ECAPA.

A successful local hash check establishes file readability and layout. The app separately tests numerical agreement after compilation. If Hybrid fails, the app restores selected FP32 stages and validates again. The full waveform NRMSE thresholds are 0.01 for Hybrid and 0.001 for FP32. These metrics measure numerical drift, not speaker identity.
