"""Inference-only loader for upstream X-VC b11679a. No training or discriminator."""
import os,sys,json,importlib,types,math
from pathlib import Path
import torch, yaml, numpy as np, torchaudio
from torch import nn
import torch.nn.functional as F
src=Path(os.environ.get('XVC_SRC','src')).resolve()
sys.path.insert(0,str(src))
# Import the upstream convolution layers without importing training losses.
pkg='models.base.modules.dac_utils'
sys.modules[pkg]=types.ModuleType(pkg)
sys.modules[pkg].__path__=[str(src/'models/base/modules/dac_utils')]
from models.codec.sac.modules.semantic_encoder import WhisperVQEncoder,WhisperVQConfig
from models.codec.sac.modules.utils.ERes2Net import ERes2Net
from transformers import WhisperFeatureExtractor
torch.set_grad_enabled(False)
torch.set_num_threads(2)
cfg=yaml.safe_load((src/'configs/xvc.yaml').read_text())
weights=torch.load(os.environ.get('XVC_PT','xvc.pt'),map_location='cpu',weights_only=True,mmap=True)['generator']
def load(name):
    opts=cfg['model']['generator'][name].copy()
    mod,attr=opts.pop('_target_').rsplit('.',1)
    if name=='semantic_encoder':
        name+='.encoder'
        with torch.device("meta"): model=WhisperVQEncoder(WhisperVQConfig.from_json_file('config.json'))
    elif name=='speaker_encoder':
        name+='.model'
        model=ERes2Net(feat_dim=80,embedding_size=192)
    else:
        model=getattr(importlib.import_module(mod),attr)(**opts)
    state={k[len(name)+1:]:v for k,v in weights.items() if k.startswith(name+'.')}
    model.load_state_dict(state,strict=True,assign=True)
    model.eval()
    for m in model.modules():
        if nn.utils.parametrize.is_parametrized(m,'weight'):
            nn.utils.parametrize.remove_parametrizations(m,'weight')
    return model
def normalize(p):
    a=np.sort(np.abs(p))
    if a[-1]<0.1:p=p/max(a[-1],1e-3)*0.1
    a=a[a>0.01]
    if len(a)>10:
        p=p*np.clip(.2/a[int(.9*len(a)):int(.99*len(a))].mean(),.1,10)
        p=p/max(1,abs(p).max())
    x=torchaudio.functional.highpass_biquad(torch.tensor(p,dtype=torch.float32),16000,40.)
    return x[None,None,:]
def features(x):
    fe=WhisperFeatureExtractor.from_pretrained('.',local_files_only=True)
    return fe(x.squeeze(1).numpy(),sampling_rate=16000,return_attention_mask=True,return_tensors='pt',padding='longest',pad_to_multiple_of=1280)
def refdata(y):
    fb=torchaudio.compliance.kaldi.fbank(y[0],num_mel_bins=80,sample_frequency=16000,dither=0.)
    sp=load('speaker_encoder')((fb-fb.mean(0))[None])[0]
    mel=load('mel_extractor')(y)
    return sp,mel
if __name__=='__main__':
    for n in ['speaker_encoder','mel_extractor','acoustic_encoder','acoustic_quantizer','semantic_adapter','prenet','acoustic_converter','acoustic_decoder','semantic_encoder']:
        print(n, flush=True)
        try:
            m=load(n)
            print(sum(p.numel() for p in m.parameters()),flush=True)
            del m
        except Exception as e: print(type(e),str(e)[:300])
