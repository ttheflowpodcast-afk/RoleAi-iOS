enum TunedParity {
    static let input: [Float] = [
        0.202931643, 0, 0, -1.17370784, 0, -1.21229529, 1.04999995, 1.05000007,
        -0.215316832, -0.6745525, 0.025033474, -0.711592674, 0, -1.27732825, 0, -1.33678818,
        1.04999995, 1.05000007, -0.215316832, -0.717355132, -0.159760475, -1.45076847, 0, -1.42660856,
        0, -1.59908235, 1.04999995, 1.05000007, -0.215316832, -0.699761152, -0.729385495, -3,
        0, 0.977895379, 0, 1.27990794, 1.04999995, -0.311069906, -0.215316832, 0.117688179,
        -0.761648655, -3, 0, 0.770865679, 0, 0.951525569, 1.04999995, -0.577158093,
        -0.215316832, 0.0729539394, -1.0571698, -3, 0, 0.685976863, 0, 0.549584329,
        1.04999995, -0.6745525, -0.215316832, 0.0868045092, -1.1483531, -3, 0, 0.268451124,
        0, 0.440378934, 1.04999995, 0.0868045092, -0.215316832, 0.0826461911, -1.15941, -3,
        0, 1.609357, 0, 1.54672742, 1.04999995, -0.729411185, -0.215316832, -0.311069906,
    ]
    static let expected: [Float] = [
        0.329234451, 0.203738168, 0.126991063, 0.0892299935, 0.0801098943, 0.0554537885, 0.0475029089, 0.0677398667,
    ]
}

func verifyContextTraining() throws {
    let params = TunedWeights.values
    let probabilities = TemporalMatcher.weights(TunedParity.input,custom:params)
    let delta = zip(probabilities,TunedParity.expected).map { abs($0-$1) }.max()!
    precondition(delta < 0.000002 && params.count == 576)
    precondition(TemporalMatcher.base(4) == params && TemporalMatcher.base(8) == TemporalWeights.values)
    let sample = MatchNetwork.Example(inputs:(0..<24).map { sin(Float($0)*0.7) },
        gram:[1,0,0,0, 0,0.5,0,0, 0,0,0.2,0, 0,0,0,0.1],
        neighbors:Array(TunedParity.input.prefix(40)))
    let row = TemporalFit.Row(sample,.initial)
    var gradient = [Float](repeating:0,count:576)
    var empty = [Float]()
    _ = TemporalFit.loss(params,row,gradient:&gradient)
    var maxError: Float = 0
    for i in 0..<576 {
        var plus = params
        var minus = params
        plus[i] += 0.002
        minus[i] -= 0.002
        let hi = TemporalFit.loss(plus,row,gradient:&empty)
        let lo = TemporalFit.loss(minus,row,gradient:&empty)
        maxError = max(maxError,abs(gradient[i]-(hi-lo)/0.004))
    }
    precondition(maxError < 0.00015)
    let train = Array(repeating:sample,count:48)
    let test = Array(repeating:sample,count:12)
    let fit = try TemporalFit.tune(.initial,train:train,validation:test,k:4) { _ in }
    precondition(fit.valid && fit.contextK == 4 && fit.context != nil)
    precondition(TemporalFit.error(fit,test,k:4) < TemporalFit.error(.initial,test,k:4))
    let data = try JSONEncoder().encode(fit)
    let restored = try JSONDecoder().decode(MatchNetwork.self,from:data)
    precondition(restored == fit)
    var invalid = fit
    invalid.context = [1]
    precondition(!invalid.valid)
    let legacy = try JSONEncoder().encode(["parameters":MatchWeights.values])
    let old = try JSONDecoder().decode(MatchNetwork.self,from:legacy)
    precondition(old == .initial)
    do {
        _ = try TemporalFit.tune(.initial,train:train,validation:test,k:4) { _ in throw CancellationError() }
        preconditionFailure("Cancellation ignored")
    } catch is CancellationError {}
    print("576 gradients, PyTorch parity, adaptation, legacy JSON, invalid lengths and cancellation",maxError,delta)
}
try verifyContextTraining()
