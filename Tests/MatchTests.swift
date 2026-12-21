func testNetwork() throws {
    let current = MatchNetwork.initial
    precondition(current.valid)
    let inputs = (0..<24).map { sin(Float($0)*5.2) }
    let gram: [Float] = [1,0,0,0, 0,0.7,0,0, 0,0,0.3,0, 0,0,0,0.1]
    let row = MatchNetwork.Example(inputs:inputs,gram:gram)
    var derivative = [Float](repeating:0,count:64)
    _ = current.loss(row,gradient:&derivative)
    var maxError: Float = 0
    for j in derivative.indices {
        var plus = current.parameters
        var minus = plus
        plus[j] += 0.002
        minus[j] -= 0.002
        let a = MatchNetwork(parameters:plus).evaluate([row])
        let b = MatchNetwork(parameters:minus).evaluate([row])
        maxError = max(maxError,abs(derivative[j]-(a-b)/0.004))
    }
    precondition(maxError < 0.00012)
    print("All 64 gradients verified. Max error",maxError)
    let mix = current.mix(inputs)
    precondition(mix.allSatisfy { $0 >= 0 } && abs(mix.reduce(0,+)-1) < 0.00001)
    let trained = try current.fit(train:Array(repeating:row,count:80),validation:Array(repeating:row,count:16),epochs:24) { _ in }
    precondition(trained.evaluate([row]) < current.evaluate([row]))
    do {
        _ = try current.fit(train:Array(repeating:row,count:80),validation:Array(repeating:row,count:16),epochs:24) { epoch in
            if epoch == 2 { throw CancellationError() }
        }
        fatalError("Cancellation ignored")
    } catch is CancellationError {}
    let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:location) }
    let file = location.appendingPathComponent("weights.json")
    var store = try MatchStore(url:file)
    let fit = MatchProfile(samples:["ref1","ref2"],network:trained,k:4,windows:80,baseline:current.evaluate([row]),adjusted:trained.evaluate([row]),created:Date())
    try store.insert(fit)
    let restored = try MatchStore(url:file)
    precondition(restored.profiles.first?.network == trained)
    let invalid = MatchProfile(samples:fit.samples,network:current,k:4,windows:80,baseline:0,adjusted:1,created:Date())
    do { try store.insert(invalid); fatalError("Invalid profile accepted") } catch is Issue {}
    precondition(store.profiles.first?.network == trained)
    try store.commit([])
    precondition(!FileManager.default.fileExists(atPath:file.path))
    print("Training, cancellation, save, reload, invalid update and deletion passed")
}
try testNetwork()
let renderPCM = (0..<96000).map { Float($0 % 800)/8000 }
precondition(RenderSelection.windows(renderPCM).count == 2)
precondition(RenderSelection.windows(Array(repeating:0,count:80000)).isEmpty)
let contour = RenderSelection.contour(renderPCM)
precondition(abs(RenderSelection.dot(contour,contour)-1)<0.001)
let silence = RenderSelection.contour([])
precondition(silence.isEmpty)
print("Render selection windows and contour checks passed")
