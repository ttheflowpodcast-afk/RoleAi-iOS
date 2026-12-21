from graphs import *
out=Path('testvectors')
out.mkdir(exist_ok=True)
# Independent data. Never put user audio, features or speech-derived weights in a release.
ref=testinput(81920)
pcm=testinput(38400)
net=load('semantic_encoder')
from run import window
import run
run.enc=net
run.ac,run.q,run.ad,run.pre,run.vc,run.dec=[load(n) for n in ('acoustic_encoder','acoustic_quantizer','semantic_adapter','prenet','acoustic_converter','acoustic_decoder')]
sp,mel=refdata(ref)
gold=window(pcm,sp,mel)
print('PyTorch',gold.std(),gold.abs().max())
ref.numpy().tofile(out/'reference.f32')
pcm.numpy().tofile(out/'source.f32')
gold.numpy().tofile(out/'expected.f32')
torch.cat([sp,mel.flatten(1)],1).numpy().tofile(out/'condition.f32')
data={'ref':ref,'pcm':pcm}
for name,p in zip(names,dependencies):
    model=get_graph(name,net).eval()
    y=model(*(data[k] for k in p.split()))
    data[name]=y
    y.numpy().tofile(Path('trace_'+name+'.f32'))
    print(name,list(y.shape),float(y.norm()))
    del model
err=(data['Wave']-gold).norm()/gold.norm()
print('NRMSE',err)
assert err<0.001
