"""Replay the exported static ML Program subset using PyTorch CPU kernels (not Core ML)."""
from checkmil import *
import numpy as np, torch,torch.nn.functional as f,struct
torch.set_num_threads(2)
torch.set_grad_enabled(False)
def decode(v,file):
    shape=tuple(int(x.constant.size) for x in v.type.tensorType.dimensions)
    if v.HasField('blobFileValue'):
        with open(file,'rb') as stream:
            stream.seek(v.blobFileValue.offset)
            magic,code,size,start=struct.unpack('<IIQQ',stream.read(24))
        assert magic==0xdeadbeef and code in (1,2) and size==2*code*np.prod(shape)
        return torch.from_numpy(np.memmap(file,dtype=('<f4' if code==2 else '<f2'),offset=start,mode='c',shape=shape))
    t=v.immediateValue.tensor
    key=t.ListFields()[0][0].name
    if key=='bytes':return torch.from_numpy(np.frombuffer(t.bytes.values,'<f2').copy().reshape(shape))
    a=list(getattr(t,key).values)
    return a[0] if key=='strings' else torch.tensor(a).reshape(shape)
def apply(op,**k):
    x,y=k.get('x'),k.get('y')
    if op=='cast':return x.to({'fp16':torch.float16,'fp32':torch.float32,'uint16':torch.int32,'int16':torch.int32,'int32':torch.int32}[k['dtype']])
    if op=='add':return x+y
    if op=='mul':return x*y
    if op=='sub':return x-y
    if op=='real_div':return x/y
    if op=='maximum':return torch.maximum(x,y)
    if op=='log':return (x+k['epsilon']).log()
    if op=='clip':return x.clamp(float(k['alpha']),float(k['beta']))
    if op in ['sqrt','square','sin','tanh','relu']:return getattr(torch,op)(x)
    if op=='gelu':return f.gelu(x,approximate='none' if k['mode']=='EXACT' else 'tanh')
    if op=='leaky_relu':return f.leaky_relu(x,float(k['alpha']))
    if op=='softplus':return f.softplus(x)
    if op=='silu':return f.silu(x)
    if op=='layer_norm':return f.layer_norm(x,x.shape[int(k['axes'][0]):],k.get('gamma'),k.get('beta'),float(k['epsilon']))
    if op=='linear':return f.linear(x,k['weight'],k.get('bias'))
    if op in ('conv','conv_transpose'):
        pads=k['pad'].tolist()
        assert pads[::2]==pads[1::2] and k['pad_type'] in ('custom','valid')
        return (f.conv2d if x.dim()==4 else f.conv1d if op=='conv' else f.conv_transpose1d)(x,k['weight'],k.get('bias'),stride=k['strides'].tolist(),padding=pads[::2],dilation=k['dilations'].tolist(),groups=int(k['groups']))
    if op=='avg_pool':return (f.avg_pool2d if x.dim()==4 else f.avg_pool1d)(x,k['kernel_sizes'].tolist(),k['strides'].tolist())
    if op=='pad':return f.pad(x,[j for a in reversed(k['pad'].reshape(-1,2).tolist()) for j in a][:2],mode=k['mode'])
    if op=='squeeze':return x.squeeze(tuple(k['axes'].tolist()))
    if op=='expand_dims':
        for i in k['axes'].tolist():x=x.unsqueeze(i)
        return x
    if op=='reshape':return x.reshape(k['shape'].tolist())
    if op=='transpose':return x.permute(k['perm'].tolist())
    if op=='tile':return x.repeat(k['reps'].tolist())
    if op=='slice_by_index':
        return x[tuple(slice(a,None if m else b) for a,b,m in zip(k['begin'].tolist(),k['end'].tolist(),k['end_mask'].tolist()))]
    if op=='gather':return x.index_select(int(k['axis']),k['indices'])
    if op=='reduce_argmin':return x.argmin(int(k['axis']),keepdim=bool(k['keep_dims']))
    if op=='reduce_max':return x.max()
    if op in ['reduce_mean','reduce_sum','reduce_l2_norm']:
        fn={'reduce_mean':torch.mean,'reduce_sum':torch.sum,'reduce_l2_norm':torch.linalg.vector_norm}[op]
        return fn(x,dim=tuple(k['axes'].tolist()),keepdim=bool(k['keep_dims']))
    if op=='split':return x.split(k['split_sizes'].tolist(),int(k['axis']))
    if op=='stack':return torch.stack(k['values'],int(k['axis']))
    if op=='concat':return torch.cat(k['values'],int(k['axis']))
    if op=='softmax':return x.softmax(int(k['axis']))
    if op=='matmul':return (x.transpose(-2,-1) if k['transpose_x'] else x)@(y.transpose(-2,-1) if k['transpose_y'] else y)
    raise KeyError(op)
def predict(p,args):
    prog=read(p)
    v={'arg'+str(i):x for i,x in enumerate(args)}
    for o in list(prog.mlProgram.functions['main'].block_specializations.values())[0].operations:
        if o.type=='const':out=decode(o.attributes['val'],p/'Data/com.apple.CoreML/weights/weight.bin')
        else:
            kv={k:[v[a.name] for a in b.arguments] for k,b in o.inputs.items()}
            kv={k:b if k=='values' else b[0] for k,b in kv.items()}
            try:
                def lift(x):
                    if isinstance(x,list): return [lift(t) for t in x]
                    return x.float() if torch.is_tensor(x) and x.dtype==torch.float16 else x
                out=apply(o.type,**{k:lift(z) for k,z in kv.items()})
            except Exception:
                print(o.type,{k:tuple(x.shape) if torch.is_tensor(x) and x.numel()>9 else str(x)[:70] for k,x in kv.items()})
                raise
        for k,x in zip(o.outputs,out if isinstance(out,tuple) else [out],strict=True):
            shape=tuple(a.constant.size for a in k.type.tensorType.dimensions)
            if torch.is_tensor(x):assert tuple(x.shape)==shape,(k.name,o.type,x.shape,shape)
            if k.type.tensorType.dataType==10 and torch.is_tensor(x):x=x.half()
            v[k.name]=x
    return v['result']
def vector(path):return torch.from_numpy(np.fromfile(path,'<f4'))
root=Path('out')
import os
def pack(name):
    p=root.parent/'hybrid'/(name+'.mlpackage')
    return p if name in {'Adapt','Fuse','Convert'} | {'Layer'+str(i) for i in range(1,8)} else root/p.name
def execute(ref,source):
    cond=predict(pack('Reference'),[ref])
    v={'Reference':cond,'source':source}
    prev='source'
    for name in ['Head']+['Layer'+str(i) for i in range(8)]+['Codes','Adapt','Acoustic','Fuse','Convert','Wave']:
        args={'Head':['source'],'Acoustic':['source'],'Fuse':['Adapt','Acoustic'],'Convert':['Fuse','Reference']}.get(name,[prev])
        y=predict(pack(name),[v[a] for a in args])
        v[name]=y
        prev=name
    return v

if __name__=='__main__':
    v=execute(*(vector('testvectors/'+k+'.f32').reshape(1,1,-1) for k in ['reference','source']))
    for key,expected,limit in [('Reference','condition',0.001),('Wave','expected',0.01)]:
        target=vector('testvectors/'+expected+'.f32')
        err=(v[key].flatten()-target).norm()/target.norm()
        print(key, float(err))
        assert err < limit
