from pathlib import Path
import coremltools.proto.Model_pb2 as S
import collections
def read(p):
 m=S.Model()
 m.ParseFromString((p/'Data/com.apple.CoreML/model.mlmodel').read_bytes())
 return m
def packs():return sorted(Path('out').glob('*.mlpackage'))
if __name__=='__main__':
 types=collections.Counter()
 for p in packs():
    m=read(p)
    v=m.description
    print(p.stem,[(a.name,list(a.type.multiArrayType.shape)) for a in list(v.input)+list(v.output)])
    ops=list(m.mlProgram.functions['main'].block_specializations.values())[0].operations
    types.update([o.type for o in ops])
 print(types)
