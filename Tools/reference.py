"""Independent PyTorch reference for each converted segment. No user audio."""
import numpy as np
import torch
import torch.nn.functional as F
import coremltools as ct

D, H, T, B, P = 1280, 20, 1500, 8, 224


def compare(bundle, kind, start, w):
    rng = np.random.default_rng(412 + start)
    inputs = {}

    def sample(name, shape):
        value = rng.standard_normal(shape, dtype=np.float32).astype(np.float16)
        inputs[name] = value
        return torch.from_numpy(value).float().squeeze(2).transpose(1, 2)

    def weight(n):
        return torch.from_numpy(w[n]).float()

    def fc(x, n):
        return F.linear(x, weight(n+".weight"), weight(n+".bias") if n+".bias" in w else None)

    def norm(x, n):
        return F.layer_norm(x, (D,), weight(n+".weight"), weight(n+".bias"))

    def attn(x, k, v, p, mask=None):
        def heads(a):
            return a.reshape(1, -1, H, D//H).transpose(1, 2)
        q = fc(x, p+".query")
        z = F.scaled_dot_product_attention(heads(q), heads(k), heads(v), attn_mask=mask)
        return fc(z.transpose(1, 2).reshape(1, -1, D), p+".out")

    def feed(x, p):
        return x + fc(F.gelu(fc(norm(x, p+"mlp_ln"), p+"mlp.0")), p+"mlp.2")

    if kind == "Ear":
        x = sample("signal", (1, 128, 1, 2*T) if start == 0 else (1,D,1,T))
        if start == 0:
            x = x.transpose(1, 2)
            for i in (1,2):
                p = "encoder.conv"+str(i)
                x = F.gelu(F.conv1d(x, weight(p+".weight"), weight(p+".bias"), stride=i, padding=1))
            x = x.transpose(1, 2) + weight("encoder.positional_embedding")
        for i in range(start, start+B):
            p = f"encoder.blocks.{i}."
            a = norm(x, p+"attn_ln")
            x = feed(x + attn(a,fc(a,p+"attn.key"),fc(a,p+"attn.value"),p+"attn"), p)
        expected = dict(encoded=norm(x,"encoder.ln_post") if start+B == 32 else x)
    elif kind == "Memory":
        x = sample("encoded",(1,D,1,T))
        expected = {key+"Audio":torch.cat([fc(x, f"decoder.blocks.{i}.cross_attn."+key)
                     for i in range(start,start+B)]) for key in ["key","value"]}
    elif kind == "Word":
        x = sample("hidden",(1,D,1,1))
        ka, va = (sample(s+"Audio",(B,D,1,T)) for s in ("key","value"))
        kp, vp = (sample(s+"Past",(B,D,1,P)) for s in ("key","value"))
        mask = np.zeros((1,1,1,P+1),dtype=np.float16)
        mask[...,7:P] = -10000
        inputs["mask"] = mask
        keys,values=[],[]
        for j in range(B):
            p = f"decoder.blocks.{start+j}."
            a = norm(x,p+"attn_ln")
            keys.append(fc(a,p+"attn.key"))
            values.append(fc(a,p+"attn.value"))
            x = x + attn(a,torch.cat([kp[j:j+1],keys[-1]],1),torch.cat([vp[j:j+1],values[-1]],1),
                         p+"attn",torch.from_numpy(mask).float())
            a = norm(x,p+"cross_attn_ln")
            x = feed(x + attn(a,ka[j:j+1],va[j:j+1],p+"cross_attn"),p)
        expected = dict(nextState=norm(x,"decoder.ln") if start+B == 32 else x,
                        keyNow=torch.cat(keys),valueNow=torch.cat(values))
    else:
        x = sample("hidden",(1,D,1,1))
        expected = dict(scores=fc(x,"decoder.token_embedding"))

    engine = ct.models.CompiledMLModel(str(bundle), compute_units=ct.ComputeUnit.CPU_AND_NE)
    actual = engine.predict(inputs)
    assert set(actual) == set(expected), actual.keys()
    scores = {}
    for key, ref in expected.items():
        ref = ref.transpose(1,2).unsqueeze(2)
        out = torch.tensor(actual[key].astype(np.float32))
        assert ref.shape == out.shape and torch.isfinite(out).all(), key
        cosine = F.cosine_similarity(ref.flatten(), out.flatten(), dim=0).item()
        rel = ((ref-out).norm()/ref.norm()).item()
        print("PARITY",bundle.name,key,"cosine",cosine,"relative L2",rel,flush=True)
        if cosine < 0.99 or rel > 0.13:
            raise ValueError("Output diverged from independent reference")
        scores[key] = dict(cosine=cosine, relativeL2=rel)
    return scores
