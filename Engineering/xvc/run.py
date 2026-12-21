from engine import *
import soundfile as sf
def init():
    global enc,ac,q,ad,pre,vc,dec
    enc,ac,q,ad,pre,vc,dec=[load(n) for n in ('semantic_encoder','acoustic_encoder','acoustic_quantizer','semantic_adapter','prenet','acoustic_converter','acoustic_decoder')]
def window(x,sp,mel):
    f=features(x)
    ids=enc(f.input_features,attention_mask=f.attention_mask).quantized_token_ids
    a=enc.embed_ids(ids)
    b=ad(a.transpose(1,2))
    z=ac(x)
    values=q(z)
    c=values[0]
    print('shapes',ids.shape,b.shape,c.shape,sp.shape,mel.shape)
    z=pre(torch.cat([b,c],1),sp)
    z=vc(z,mel,sp)
    return dec(z)
