"""Re-export selected original RoleAi FP32 programs. Requires coremltools 8.3.0."""
from pathlib import Path
import sys,os,collections,gc,ctypes
import coremltools as ct
from coremltools.converters.mil.frontend.milproto.load import load
root=Path(os.environ.get('XVC_ROOT','.'))
def convert(name):
    src=root/'out'/(name+'.mlpackage')
    dest=root/'hybrid'/src.name
    spec=ct.utils.load_spec(str(src))
    prog=load(spec,spec.specificationVersion,file_weights_dir=str(src/'Data/com.apple.CoreML/weights'))
    dest.parent.mkdir(exist_ok=True)
    out=ct.convert(prog,source='milinternal',convert_to='mlprogram',minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.transform.FP16ComputePrecision(op_selector=lambda op: True),skip_model_load=True)
    now=out.get_spec()
    assert list(now.description.input)==list(spec.description.input)
    assert list(now.description.output)==list(spec.description.output)
    ops=list(now.mlProgram.functions['main'].block_specializations.values())[0].operations
    print(name,len(ops),collections.Counter(o.type for o in ops)['cast'],flush=True)
    out.save(str(dest))
if __name__=='__main__':
    for name in sys.argv[1:] or ['Layer'+str(i) for i in range(1,8)]+['Adapt','Fuse','Convert']:
        convert(name)
        gc.collect()
        if sys.platform.startswith("linux"): ctypes.CDLL(None).malloc_trim(0)
