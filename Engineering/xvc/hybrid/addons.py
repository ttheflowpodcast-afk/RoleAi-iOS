import sys,torch, torch.nn as nn,torch.nn.functional as F,math,numpy as np
from pathlib import Path
torch.set_num_threads(2)
torch.set_grad_enabled(False)
torch.manual_seed(311)
base=Path('extra')
base.mkdir(exist_ok=True)
class Noise(nn.Module):
    def __init__(self):
        super().__init__()
        from gt.gtcrn import GTCRN,SFE
        self.net=GTCRN().eval()
        self.net.load_state_dict(torch.load('gt/model_trained_on_dns3.tar',map_location='cpu',weights_only=True)['model'])
        w=torch.hann_window(512).sqrt()
        d=torch.fft.rfft(torch.eye(512,dtype=torch.float64),dim=-1).T
        self.register_buffer('stft',(torch.cat([d.real,d.imag]).float()*w)[:,None,:])
        b=torch.ones(257)/256
        b[[0,-1]]/=2
        self.register_buffer('inv',self.stft*torch.cat([b,b])[:,None,None])
    def forward(self,x):
        x=F.pad(x[:,None,:],(256,256),mode='reflect')
        r,i=F.conv1d(x,self.stft,stride=256).chunk(2,dim=1)
        y=self.net(torch.stack((r,i),dim=-1))
        return F.conv_transpose1d(torch.cat([y[...,0],y[...,1]],1),self.inv,stride=256)[:,0,256:-256]
class Speaker(nn.Module):
    def __init__(self):
        super().__init__()
        from speechbrain.lobes.models.ECAPA_TDNN import ECAPA_TDNN
        from speechbrain.lobes.features import Fbank
        self.net=ECAPA_TDNN(input_size=80,channels=[1024,1024,1024,1024,3072],kernel_sizes=[5,3,3,3,1],dilations=[1,2,3,4,1],attention_channels=128,lin_neurons=192).eval()
        self.net.load_state_dict(torch.load('embedding_model.ckpt',map_location='cpu',weights_only=True))
        self.fb=Fbank(n_mels=80)
        d=torch.fft.rfft(torch.eye(400,dtype=torch.float64),dim=-1).T
        self.register_buffer('stft',(torch.cat([d.real,d.imag]).float()*torch.hamming_window(400))[:,None,:])
        self.fb.compute_fbanks.log_mel=False
        self.register_buffer('mel',self.fb.compute_fbanks(torch.eye(201)[None])[0])
        self.fb.compute_fbanks.log_mel=True
    def forward(self,x):
        r,i=F.conv1d(F.pad(x[:,None,:],(200,200),mode='constant'),self.stft,stride=160).chunk(2,dim=1)
        v=((r*r+i*i).transpose(1,2)@self.mel).clamp(min=1e-10).log()*(10/math.log(10))
        v=torch.maximum(v,v.max()-80)
        return self.net(v-v.mean(1,keepdim=True)).reshape(1,192)
def sfe(self,x):
    y=F.pad(x,(1,1))
    return torch.stack((y[:,:,:,:-2],x,y[:,:,:,2:]),dim=2).flatten(1,2)
def export(name):
    noise=name=='GTCRN'
    model=(Noise() if noise else Speaker()).eval()
    n=38400 if noise else 48000
    x=(torch.arange(n)*0.083).sin()[None,:]*0.1+torch.randn(1,n)*0.02
    if noise:
        w=torch.hann_window(512).sqrt()
        ref=torch.istft(torch.view_as_complex(model.net(torch.view_as_real(torch.stft(x,512,256,512,w,return_complex=True))).contiguous()),512,256,512,w)
        from gt.gtcrn import SFE
        SFE.forward=sfe
    else:
        v=model.fb(x)
        ref=model.net(v-v.mean(1,keepdim=True)).reshape(1,192)
    y=model(x)
    err=(ref-y).norm()/ref.norm()
    print(name,'source NRMSE',err,flush=True)
    assert err<0.001
    traced=torch.jit.trace(model,x,check_trace=False)
    z=x.flip(1)
    torch.testing.assert_close(traced(z),model(z))
    import coremltools as ct
    pipeline=ct.PassPipeline.DEFAULT
    # Preserve normalization after grouped transposed convolution.
    if noise: pipeline.remove_passes({"common::fuse_conv_batchnorm"})
    out=ct.convert(traced,pass_pipeline=pipeline,inputs=[ct.TensorType(name='pcm',shape=x.shape,dtype=np.float32)],outputs=[ct.TensorType(name='result',dtype=np.float32)],compute_precision=ct.precision.FLOAT32,minimum_deployment_target=ct.target.iOS17,convert_to='mlprogram',skip_model_load=True)
    out.save(str(base/(name+'.mlpackage')))
    for suf,t in [('In',x),('Out',y)]:t.numpy().tofile(base/(name+suf+'.f32'))
    print(name,'done')
export(sys.argv[1])
