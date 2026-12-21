// Concatenate AudioReadPlan.swift and ReferencePath.swift before this file.
let silent = [Float](repeating: 0,count:80000)
do {
    _ = try ReferencePath.analyze(silent,clip:0)
    fatalError("Silent reference accepted")
} catch is Issue {}
var reference = silent
for index in (100*320)..<(150*320) { reference[index] = 0.06 }
for index in (124*320)..<(125*320) { reference[index] = 1 }
let frames = try ReferencePath.analyze(reference,clip:3)
precondition(frames.count == 250 && frames[124]!.penalty > 0 && frames[125]!.penalty == 0)
precondition(frames[95] != nil && frames[94] == nil && frames[155] == nil && frames[154] != nil)
precondition(frames[75]!.clip == 3 && frames[75]!.position == 75)
let options = [
    ReferencePath.Frame(clip: 0,position: 10,penalty: 0),
    ReferencePath.Frame(clip: 1,position: 11,penalty: 0),
    ReferencePath.Frame(clip: 0,position: 11,penalty: 0),
    ReferencePath.Frame(clip: 0,position: 80,penalty: 0)
]
let smooth = ReferencePath.best(indices:[0,3,1,2],values:[1,0.5,0.91,0.9],width:2,frames:options)
precondition(smooth == [0,1])
let clear = ReferencePath.best(indices:[0,3,1,2],values:[1,0.5,0.99,0.9],width:2,frames:options)
precondition(clear == [0,0])
print("Silence, clipping, real frame positions, clip transitions and path scoring passed")
var similarity = [Float](repeating:0,count:3072)
similarity[0] = 1
similarity[1024] = 1
similarity[2049] = 1
var values = [Float](repeating:0,count:3072)
values[1024] = 1
values[2048] = 2
ReferencePath.blend(&values,normalized:similarity)
precondition(abs(values[0]-0.12) < 0.0001 && abs(values[1024]-0.88) < 0.0001 && values[2048] == 2)
print("Conditional blending and phoneme boundary preservation passed")
