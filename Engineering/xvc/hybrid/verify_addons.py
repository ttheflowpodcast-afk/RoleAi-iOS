from mixed import *
def extra(op,**k):
    x,y=k.get('x'),k.get('y')
    if op=='pow':return x.pow(y)
    if op in ('sigmoid','relu'):return getattr(torch,op)(x)
    if op=='less':return x<y
    if op=='scatter':
        if k['mode']=='add':return k['data'].index_add(int(k['axis']),k['indices'].long().flatten(),k['updates'])
        assert k['mode']=='update'
        return k['data'].index_copy(int(k['axis']),k['indices'].long().flatten(),k['updates'])
    if op=='batch_norm':return f.batch_norm(x,k['mean'],k['variance'],k['gamma'],k['beta'],False,eps=float(k['epsilon']))
    if op=='reverse':return x.flip(k['axes'].tolist())
    if op=='pad':
        pads=[j for a in reversed(k['pad'].reshape(-1,2).tolist()) for j in a]
        while len(pads)>2 and pads[-2:]==[0,0]:pads=pads[:-2]
        return f.pad(x,pads,mode=k['mode'])
    if op in ('conv','conv_transpose'):
        pads=k['pad'].tolist()
        assert pads[::2]==pads[1::2] and k['pad_type'] in ('custom','valid')
        fn=getattr(f,op+str(x.dim()-2)+'d')
        return fn(x,k['weight'],k.get('bias'),stride=k['strides'].tolist(),padding=pads[::2],dilation=k['dilations'].tolist(),groups=int(k['groups']))
    if op=='slice_by_index':
        for key in ['begin_mask','end_mask','squeeze_mask','stride']:k.setdefault(key,torch.full_like(k['begin'],int(key=='stride')))
        return x[tuple(a if s else slice(None if j else a,None if m else b,h) for a,b,m,j,s,h in zip(k['begin'].tolist(),k['end'].tolist(),k['end_mask'].tolist(),k['begin_mask'].tolist(),k['squeeze_mask'].tolist(),k['stride'].tolist()))]
    if op=='gather' and k['indices'].dim()==0:return x.select(int(k['axis']),int(k['indices']))
    return apply(op,**k)
def run(block,inputs,outer):
    v=dict(outer)
    for key,x in zip(block.inputs,inputs):v[key.name]=x
    for o in block.operations:
        if o.type=='const':out=decode(o.attributes['val'],file)
        elif o.type=='while_loop':
            out=[v[a.name] for a in o.inputs['loop_vars'].arguments]
            for _ in range(512):
                if not run(o.blocks[0],out,v)[0]:break
                out=run(o.blocks[1],out,v)
            out=tuple(out)
        else:
            kv={k:[v[a.name] for a in b.arguments] for k,b in o.inputs.items()}
            kv={k:b if k=='values' else b[0] for k,b in kv.items()}
            try:out=extra(o.type,**kv)
            except Exception:
                print(o.type,{k:tuple(x.shape) if torch.is_tensor(x) and x.numel()>9 else str(x)[:70] for k,x in kv.items()});raise
        for key,x in zip(o.outputs,out if isinstance(out,tuple) else [out],strict=True):
            shape=tuple(a.constant.size for a in key.type.tensorType.dimensions)
            if torch.is_tensor(x):assert tuple(x.shape)==shape,(key.name,o.type,x.shape,shape)
            v[key.name]=x
    return [v[n] for n in block.outputs]
for name in ['ECAPA','GTCRN']:
    p=Path('extra')/(name+'.mlpackage')
    file=p/'Data/com.apple.CoreML/weights/weight.bin'
    prog=read(p)
    block=list(prog.mlProgram.functions['main'].block_specializations.values())[0]
    x=vector(p.parent/(name+'In.f32'))
    result=run(block,[],{'pcm':x[None]})[0].flatten()
    y=vector(p.parent/(name+'Out.f32'))
    err=(result-y).norm()/y.norm()
    print(name,err,flush=True)
    assert err<0.01
