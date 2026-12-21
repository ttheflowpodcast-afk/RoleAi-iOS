from graphs import *
import coremltools as ct
import gc,traceback
target=Path(os.environ.get('XVC_OUTPUT','out'))
target.mkdir(exist_ok=True)
shapes={'ref':(1,1,81920),'pcm':(1,1,38400),'Reference':(1,33088),'Codes':(1,1280,30),'Wave':(1,1,38400)}
for n in names[1:10]:shapes[n]=(1,120,1280)
for n in ('Adapt','Acoustic','Fuse','Convert'):shapes[n]=(1,1024,120)
torch.manual_seed(777)
def export(n):
    print('EXPORT',n,flush=True)
    d=dependencies[names.index(n)].split()
    model=get_graph(n,enc).eval()
    for layer in model.modules():
        if isinstance(layer,nn.Hardtanh):
            layer.min_val=float(layer.min_val)
            layer.max_val=float(layer.max_val)
        if type(layer).__name__=='Snake1d':
            def snake(self,x):
                return x+(self.alpha+1e-9).reciprocal()*torch.sin(self.alpha*x).square()
            layer.forward=types.MethodType(snake,layer)
    inp=tuple(torch.randn(shapes[p])*.1 for p in d)
    traced=torch.jit.trace(model,inp,check_trace=False)
    test=tuple(torch.randn_like(x)*.03 for x in inp)
    y=model(*test)
    assert tuple(y.shape)==shapes[n] and y.isfinite().all()
    torch.testing.assert_close(traced(*test),y)
    graph=ct.convert(traced,inputs=[ct.TensorType(name='arg'+str(i),dtype=np.float32,shape=tuple(x.shape)) for i,x in enumerate(inp)],
             outputs=[ct.TensorType(name='result',dtype=np.float32)],convert_to='mlprogram',
             minimum_deployment_target=ct.target.iOS17,compute_precision=ct.precision.FLOAT32,skip_model_load=True)
    dest=target/(n+'.mlpackage')
    graph.save(str(dest))
    spec=ct.models.MLModel(str(dest),skip_model_load=True).get_spec()
    assert list(spec.description.output[0].type.multiArrayType.shape)==list(shapes[n])
    print('DONE',n,flush=True)
failed=[]
enc=None
for n in (sys.argv[1:] or names):
    if n in names[1:11] and enc is None:enc=load('semantic_encoder')
    try:export(n)
    except Exception:
        failed.append(n)
        print('FAIL',n,flush=True)
        traceback.print_exc()
    gc.collect()

if failed: raise RuntimeError(failed)
