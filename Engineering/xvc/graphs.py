"""Exact fixed-window graph boundaries for RoleAi. The reference uses 5.12 s and the source 2.4 s."""
from engine import *
class Spectrum(nn.Module):
    def __init__(self,fft,window,hop,kaldi=False):
        super().__init__()
        self.pad=0 if kaldi else fft//2
        self.hop=hop
        w=torch.eye(len(window),dtype=torch.float64)
        if kaldi:
            w-=w.mean(1,keepdim=True)
            w=w-.97*torch.cat((w[:,:1],w[:,:-1]),1)
        f=torch.fft.rfft(w*window.double(),n=fft)
        self.register_buffer('basis',torch.cat((f.real,f.imag),dim=1).t().float()[:,None,:])
    def forward(self,x):
        if self.pad:
            x=F.pad(x,(self.pad,self.pad),mode='reflect')
        a,b=F.conv1d(x,self.basis,stride=self.hop).chunk(2,1)
        return a*a+b*b
class Reference(nn.Module):
    def __init__(self):
        super().__init__()
        self.speaker=load('speaker_encoder')
        self.fft=Spectrum(1024,F.pad(torch.hann_window(640),(192,192)),320)
        self.kaldi=Spectrum(512,torch.hann_window(400,periodic=False)**.85,160,True)
        self.register_buffer('mel',load('mel_extractor').mel_extractor.mel_scale.fb.t()[:,:,None])
        bank=torchaudio.compliance.kaldi.get_mel_banks(80,512,16000.,20.,0.,100.,-500.,1.)[0]
        self.register_buffer('bank',F.pad(bank,(0,1))[:,:,None])
    def forward(self,x):
        f=F.conv1d(self.kaldi(x),self.bank).clamp(min=1.1920928955078125e-7).log().transpose(1,2)
        sp=self.speaker(f-f.mean(1,keepdim=True))[0]
        y=F.conv1d(self.fft(x).sqrt(),self.mel)
        y=(y+1e-9).log()*(20/math.log(10))
        y=torch.maximum(y,y.max()-80)
        return torch.cat((sp,y.flatten(1)),1)
class Head(nn.Module):
    def __init__(self,m):
        super().__init__()
        self.fft=Spectrum(400,torch.hann_window(400),160)
        self.register_buffer('mel',torch.tensor(WhisperFeatureExtractor.from_pretrained('.',local_files_only=True).mel_filters.T,dtype=torch.float32)[:,:,None])
        self.a,self.b=m.conv1,m.conv2
        self.register_buffer('pos',m.embed_positions.weight[:120].clone())
    def forward(self,x):
        y=F.conv1d(self.fft(x)[:,:,:-1],self.mel).clamp(min=1e-10).log()/math.log(10)
        y=(torch.maximum(y,y.max()-8)+4)*.25
        return F.gelu(self.b(F.gelu(self.a(y)))).transpose(1,2)+self.pos
class Block(nn.Module):
    def __init__(self,m,i):
        super().__init__()
        self.parts=nn.ModuleList(list(m.layers)[2*i:2*i+2])
    def forward(self,x):
        for layer in self.parts:x=layer(x,None,None)[0]
        return x
def nearest(x,book):
    # Explicit distances avoid exporting an unsupported tuple-valued torch.min.
    dist=book.square().sum(1)[None,:]+x.square().sum(1,keepdim=True)-2*(x@book.t())
    return dist.argmin(1)
class Codes(nn.Module):
    def __init__(self,m):
        super().__init__()
        self.book=m.codebook
    def forward(self,x):
        t=F.avg_pool1d(x.transpose(1,2),4).transpose(1,2).reshape(30,1280)
        idx=nearest(t,self.book.weight)
        return self.book(idx).t().unsqueeze(0)
class Acoustic(nn.Module):
    def __init__(self):
        super().__init__()
        self.m=load('acoustic_encoder')
        self.q=load('acoustic_quantizer')
    def forward(self,x):
        z=self.q.in_project(self.m(x))
        code=self.q.codebook.weight
        idx=nearest(F.normalize(z.squeeze(0).t()),F.normalize(code))
        vals=self.q.codebook(idx).t().unsqueeze(0)
        return self.q.out_project(z+(vals-z))
class Fuse(nn.Module):
    def __init__(self):
        super().__init__()
        self.pre=load('prenet')
    def forward(self,a,b):
        return self.pre(torch.cat((a,b),1))
class Converter(nn.Module):
    def __init__(self):
        super().__init__()
        self.v=load('acoustic_converter')
    def forward(self,x,r):
        return self.v(x,r[:,192:].reshape(1,128,257),r[:,:192])
names=['Reference','Head']+['Layer'+str(i) for i in range(8)]+['Codes','Adapt','Acoustic','Fuse','Convert','Wave']
dependencies=['ref','pcm']+['Head']+names[2:10]+['Codes','pcm','Adapt Acoustic','Fuse Reference','Convert']
def get_graph(n,enc=None):
    if n=='Reference':return Reference()
    if n=='Head':return Head(enc)
    if n.startswith('Layer'):return Block(enc,int(n[-1]))
    if n=='Codes':return Codes(enc)
    if n=='Adapt':return load('semantic_adapter')
    if n=='Acoustic':return Acoustic()
    if n=='Fuse':return Fuse()
    if n=='Convert':return Converter()
    if n=='Wave':return load('acoustic_decoder')
    raise KeyError(n)
def testinput(t):
    g=torch.Generator().manual_seed(111)
    r=torch.arange(t)/16000.
    return (0.12*torch.sin(r*2*math.pi*(180+170*r))+.008*torch.randn(t,generator=g))[None,None]
