enum Parity {
    static let input: [Float] = [
        0.83998251, 0, 0, -1.63201904, 0, -2.18987656, 1.05000043, 1.05000043,
        -0.548935533, -0.363208115, 0.653563499, -0.745676041, 0, -1.81992531, 0, -2.10279918,
        1.05000043, -1.56817102, -0.548935533, -0.753906369, 0.3626616, -1.90928364, 0, -1.63243484,
        0, -2.36919546, 1.05000043, -1.59756303, -0.548935533, 0.0378745794, -0.768528461, -3,
        0, -0.405439287, 0, -1.36646056, 1.05000043, 0.0378745794, -0.548935533, 0.169671893,
        -0.777172089, -3, 0, -0.903336406, 0, -1.54473114, 1.05000043, 0.169671893,
        -0.548935533, -0.476373732, -0.853765607, -3, 0, -0.350858122, 0, -0.746497035,
        1.05000043, -0.746733904, -0.548935533, -0.468829751, -1.04274511, -3, 0, 0.0379782915,
        0, -0.574198067, 1.05000043, -0.363208115, -0.548935533, 0.387360871, -1.04631984, -3,
        0, -0.435647964, 0, -0.153856725, 1.05000043, -1.00384736, -0.548935533, -0.197144151,
    ]
    static let expected: [Float] = [
        0.551607966, 0.180708691, 0.139658034, 0.0238331221, 0.0274069402, 0.0311269984, 0.0192230213, 0.0264352225,
    ]
}

let probabilities = TemporalMatcher.weights(Parity.input)
precondition(TemporalWeights.values.count == 576 && probabilities.count == 8)
let difference = zip(probabilities,Parity.expected).map { abs($0-$1) }.max()!
precondition(difference < 0.000002)
precondition(TemporalMatcher.weights([]).isEmpty)
precondition(TemporalMatcher.weights([.zero]).isEmpty)
for i in 1...8 {
    let w = TemporalMatcher.weights(Array(Parity.input.prefix(10*i)))
    precondition(w.count == i && abs(w.reduce(0,+)-1) < 0.000001 && w.allSatisfy { $0 >= 0 && $0.isFinite })
}
let quiet = [Float](repeating:0,count:320)
let active = [Float](repeating:0.02,count:320)
precondition(VoiceActivity.rows(quiet+active+quiet,first:0,count:3) == [1])
precondition(VoiceActivity.rows(quiet+active+quiet,first:1,count:2) == [0])
precondition(VoiceActivity.rows(quiet,first:1,count:2).isEmpty)
precondition(VoiceActivity.rows(quiet,first:0,count:1).isEmpty)
let original = Portrait.preset("شخصية")
precondition(original.style >= 0 && original.style < Portrait.count)
let payload = try JSONEncoder().encode(["A":original])
let decoded = try JSONDecoder().decode([String:Portrait].self,from:payload)
precondition(decoded["A"] == original)
print("Portrait, activity and temporal softmax verified. Max PyTorch deviation",difference)
