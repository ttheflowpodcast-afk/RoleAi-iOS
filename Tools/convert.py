"""Export original OpenAI Whisper large-v3 to fixed-shape mobile ML Programs."""
import gc
import hashlib
import json
import pathlib
import shutil
import sys

import numpy as np
import coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types

D, H, T, B, P, V = 1280, 20, 1500, 8, 224, 51866
WEIGHTS = "e5b1a55b89c1367dacf97e3e19bfd829a01529dbfdeefa8caeb59b3f1b81dadb"
target = ct.target.iOS18
fp = types.fp16


def tensor(*shape):
    return mb.TensorSpec(shape, dtype=fp)


def layer(x, weights, name, stride=1):
    w = weights[name + ".weight"]
    args = {}
    if name + ".bias" in weights:
        args["bias"] = weights[name + ".bias"]
    width = 1 if w.ndim == 2 else w.shape[-1]
    return mb.conv(x=x, weight=w.reshape(w.shape[0], w.shape[1], 1, width),
                   strides=[1, stride], pad_type="custom", pad=[0, 0, width//2, width//2], **args)


def norm(x, weights, name):
    a = mb.layer_norm(x=mb.cast(x=x, dtype="fp32"), axes=[1],
                      gamma=weights[name+".weight"].astype("f"),
                      beta=weights[name+".bias"].astype("f"), epsilon=1e-5)
    return mb.cast(x=a, dtype="fp16")


def heads(x):
    a = mb.reshape(x=x, shape=[1, H, D//H, int(x.shape[3])])
    return mb.transpose(x=a, perm=[0, 1, 3, 2])


def attention(q, k, v, mask=None):
    extra = {} if mask is None else dict(attn_mask=mask)
    y = mb.scaled_dot_product_attention(query=heads(q), key=heads(k), value=heads(v), **extra)
    return mb.reshape(x=mb.transpose(x=y, perm=[0, 1, 3, 2]), shape=[1, D, 1, int(q.shape[3])])


def feed(x, w, prefix):
    h = layer(norm(x, w, prefix+"mlp_ln"), w, prefix+"mlp.0")
    return mb.add(x=x, y=layer(mb.gelu(x=h), w, prefix+"mlp.2"))


def graph(kind, start, w):
    if kind == "Ear":
        @mb.program(input_specs=[tensor(1, 128, 1, T*2) if start == 0 else tensor(1, D, 1, T)], opset_version=target)
        def encoder(signal):
            x = signal
            if start == 0:
                x = mb.gelu(x=layer(x, w, "encoder.conv1"))
                x = mb.gelu(x=layer(x, w, "encoder.conv2", 2))
                x = mb.add(x=x, y=w["encoder.positional_embedding"].T[None, :, None, :])
            for i in range(start, start+B):
                p = f"encoder.blocks.{i}."
                a = norm(x, w, p+"attn_ln")
                y = attention(*(layer(a, w, p+"attn."+n) for n in ("query","key","value")))
                x = feed(mb.add(x=x, y=layer(y, w, p+"attn.out")), w, p)
            if start+B == 32:
                x = norm(x, w, "encoder.ln_post")
            return mb.identity(x=x, name="encoded")
        return encoder
    if kind == "Memory":
        @mb.program(input_specs=[tensor(1, D, 1, T)], opset_version=target)
        def projections(encoded):
            def project(n):
                items = [layer(encoded, w, f"decoder.blocks.{i}.cross_attn."+n) for i in range(start, start+B)]
                return mb.concat(values=items, axis=0, name=n+"Audio")
            return project("key"), project("value")
        return projections
    if kind == "Word":
        @mb.program(input_specs=[tensor(1, D, 1, 1), tensor(B, D, 1, T), tensor(B, D, 1, T),
                                  tensor(B, D, 1, P), tensor(B, D, 1, P), tensor(1, 1, 1, P+1)], opset_version=target)
        def decoder(hidden, keyAudio, valueAudio, keyPast, valuePast, mask):
            x = hidden
            ks, vs = [], []
            for j in range(B):
                p = f"decoder.blocks.{j+start}."
                def select(a):
                    return mb.slice_by_index(x=a, begin=[j,0,0,0], end=[j+1,D,1,int(a.shape[3])])
                a = norm(x, w, p+"attn_ln")
                q,k,v = [layer(a, w, p+"attn."+n) for n in ("query","key","value")]
                ks.append(k)
                vs.append(v)
                y = attention(q, mb.concat(values=[select(keyPast), k], axis=3),
                              mb.concat(values=[select(valuePast), v], axis=3), mask)
                x = mb.add(x=x, y=layer(y, w, p+"attn.out"))
                q = layer(norm(x, w, p+"cross_attn_ln"), w, p+"cross_attn.query")
                y = attention(q, select(keyAudio), select(valueAudio))
                x = feed(mb.add(x=x, y=layer(y, w, p+"cross_attn.out")), w, p)
            if start+B == 32:
                x = norm(x, w, "decoder.ln")
            return (mb.identity(x=x, name="nextState"), mb.concat(values=ks, axis=0, name="keyNow"),
                    mb.concat(values=vs, axis=0, name="valueNow"))
        return decoder
    assert kind == "Lexicon"
    @mb.program(input_specs=[tensor(1, D, 1, 1)], opset_version=target)
    def head(hidden):
        table = w["decoder.token_embedding.weight"]
        logits = [mb.conv(x=hidden, weight=table[i:i+8192, :, None, None]) for i in range(0,V,8192)]
        return mb.concat(values=logits, axis=1, name="scores")
    return head


def convert(program):
    return ct.convert(program, source="milinternal", convert_to="mlprogram", minimum_deployment_target=target,
                      compute_precision=ct.precision.FLOAT32, compute_units=ct.ComputeUnit.CPU_AND_NE,
                      skip_model_load=True)


def digest(file):
    with file.open("rb") as handle:
        return hashlib.file_digest(handle,"sha256").hexdigest()


def export(root):
    import torch
    import subprocess
    import tempfile
    from reference import compare
    torch.set_num_threads(3)
    assert digest(root/"large-v3.pt") == WEIGHTS
    checkpoint = torch.load(str(root/"large-v3.pt"), map_location="cpu", mmap=True, weights_only=True)
    dims=checkpoint['dims']
    assert (dims['n_vocab'],dims['n_audio_layer'],dims['n_text_layer'],dims['n_audio_state']) == (V,32,32,D)
    w = {k:v.numpy().astype(np.float16,copy=False) for k,v in checkpoint["model_state_dict"].items()}
    out = root/"dist"
    out.mkdir(exist_ok=True)
    np.load(root/"mel_filters.npz")["mel_128"].astype('<f4').tofile(out/"Filter.bin")
    w["decoder.positional_embedding"][:P].astype('<f2').tofile(out/"Position.bin")
    shutil.copy(root/"multilingual.tiktoken",out/"Vocabulary.txt")
    shutil.copy("Tools/OpenAI-Whisper-LICENSE",out/"LICENSE.txt")
    checks, locations = {}, []
    # Preserve each compiled bundle exactly as emitted by Apple's compiler.
    for kind in ["Ear","Memory","Word","Lexicon"]:
        for part in (range(4) if kind != "Lexicon" else [0]):
            name = kind + (str(part) if kind != "Lexicon" else "")
            print("Exporting", name, flush=True)
            with tempfile.TemporaryDirectory(dir=root) as tmp:
                package = pathlib.Path(tmp)/(name+".mlpackage")
                model = convert(graph(kind,part*B,w))
                model.save(str(package))
                del model
                gc.collect()
                subprocess.run(["xcrun","coremlcompiler","compile",str(package),str(out)],check=True)
            bundle = out/(name+".mlmodelc")
            checks[name] = compare(bundle, kind, part*B, w)
            if kind == "Lexicon":
                import mmap
                # Reference the same verified FP16 bytes for input and output tokens.
                # No duplicate 133 MB embedding file on the phone.
                table = w["decoder.token_embedding.weight"]
                file = bundle/"weights/weight.bin"
                with file.open("rb") as handle, mmap.mmap(handle.fileno(), 0, access=mmap.ACCESS_READ) as data:
                    for i in range(0,V,8192):
                        raw = table[i:i+8192].astype('<f2').tobytes()
                        pos = data.find(raw[:512])
                        if pos < 0 or data[pos:pos+len(raw)] != raw:
                            raise ValueError("Unrecognized embedding layout")
                        locations.append(pos)
            gc.collect()
    files = []
    assets = root/"assets"
    assets.mkdir()
    for path in sorted(out.rglob("*")):
        if not path.is_file(): continue
        assert not path.is_symlink()
        sha = digest(path)
        name = sha + ".bin"
        files.append(dict(path=str(path.relative_to(out)), size=path.stat().st_size, sha256=sha))
        dest = assets/name
        if not dest.exists(): path.rename(dest)
    data = dict(version=1, checkpoint=WEIGHTS, files=files, offsets=locations, checks=checks)
    (assets/"Catalog.json").write_text(json.dumps(data,indent=2,sort_keys=True))
    shutil.copy("Tools/OpenAI-Whisper-LICENSE",assets/"LICENSE.txt")
    print("Validated bundles",len(checks),"files",len(files),"bytes",sum(x["size"] for x in files),flush=True)


if __name__ == "__main__":
    export(pathlib.Path(sys.argv[1]))
