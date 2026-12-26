func testXVC() throws {
    let silence = [Float](repeating:0,count:81920)
    let empty = try XVCSignal.choose(silence)
    precondition(empty == nil)
    let a = (0..<80000).map { Float(sin(Double($0)*0.073)*0.3) }
    guard let ref = try XVCSignal.choose(a) else { preconditionFailure("5 s rejected") }
    precondition(ref.audio.count == 81920)
    let x = try XVCSignal.prepare(ref.audio)
    precondition(x.allSatisfy { $0.isFinite && abs($0) <= 1 })
    let v = XVCSignal.context(x,at:0)
    precondition(v.count == 38400 && v[6400] == x[0] && v[0] == 0)
    let identical = try XVCSignal.error(a,a)
    precondition(identical == 0)
    let dc = try XVCSignal.choose([Float](repeating:0.2,count:81920))
    precondition(dc == nil)
    let clear = try XVCSignal.choose(a)
    let clipped = try XVCSignal.choose(a.map { max(-1,min(1,$0*8)) })
    precondition(clear!.score > clipped!.score)
    // 8 ms of digital silence in otherwise active frames should lower the
    // score without rejecting a short but usable five-second reference.
    var broken = a
    for frame in stride(from: 8, to: 230, by: 4) {
        let start = frame*320+96
        broken.replaceSubrange(start..<(start+128),with:repeatElement(Float.zero,count:128))
    }
    let faulty = try XVCSignal.choose(broken)
    precondition(faulty != nil && clear!.score > faulty!.score)
    let combined = broken + broken + a + a
    let chosen = try XVCSignal.choose(combined)
    precondition(chosen!.score > faulty!.score)
    for hop in XVCStream.hops {
        var tail = [Float]()
        let offset = 32000-hop
        let first = try XVCSignal.center(v,offset:offset,count:hop,tail:&tail)
        let last = tail[0]
        let second = try XVCSignal.center([Float](repeating:0.2,count:38400),offset:offset,count:hop,tail:&tail)
        precondition(first.count == hop)
        precondition(second[0] == last && abs(second[639]-0.2)<1e-5)
        for length in [1,6399,6400,hop-1,hop,hop+6401,168323] {
            let source = (0..<length).map { Float($0)/Float(length) }
            var stream = XVCStream(initial:hop)
            var queue = [Float]()
            var recovered = [Float]()
            var played = 0
            var cursor = 0
            while cursor < source.count || !queue.isEmpty {
                let end = min(cursor+1873,source.count)
                queue.append(contentsOf:source[cursor..<end])
                cursor = end
                if let frame = stream.take(&queue, finishing:cursor == source.count) {
                    precondition(frame.pcm.count == 38400)
                    let start = stream.offset
                    recovered += frame.pcm[start..<(start+frame.count)]
                    let y = try stream.synthesize(frame.pcm,source:frame.pcm,count:frame.count)
                    precondition(y.allSatisfy { $0.isFinite && abs($0) <= 0.961 })
                    played += y.count
                    stream.observe(seconds:0.95,backlog:0)
                }
            }
            precondition(recovered == source && played == length)
        }
    }
    precondition(XVCStream.initialHop(seconds:0.111) == 2560)
    precondition(XVCStream.initialHop(seconds:0.6) == 15360)
    precondition(XVCStream.initialHop(seconds:2.5) == 25600)
    var budget = XVCStream(initial:10240)
    budget.observe(seconds:0.6,backlog:0.6)
    precondition(budget.hop == 10240)
    budget.observe(seconds:0.6,backlog:0.6)
    precondition(budget.hop == 15360)
    budget.observe(seconds:0.1,backlog:2.0)
    precondition(budget.hop == 20480)
    var fast = XVCStream(initial:10240)
    for _ in 0..<48 { fast.observe(seconds:0.09,backlog:0.09) }
    precondition(fast.hop == 2560 && fast.nextStart == 2560)
    fast.observe(seconds:0.09,backlog:0.09,gaps:1)
    precondition(fast.hop == 3840)
    print("Adaptive live blocks, changing context, exact timeline, partial drain and reference quality passed")
    let id = XVCReferenceRank.summarize([1,0],[0,1])
    precondition(abs(id.vector[0]-0.707107) < 0.00001 && id.consistency == 0)
    precondition(XVCReferenceRank.summarize([1,0],[-1,0]).vector == [1,0])
    precondition(XVCReferenceRank.best(scores:[0.6,0.7,0.65,0.9],vectors:[[1,0],[1,0],[1,0],[0,1]]) == 1)
    precondition(XVCReferenceRank.best(scores:[0.1,0.7],vectors:[]) == 1)
    precondition(XVCReferenceRank.best(scores:[],vectors:[]) == nil)
    let parts = XVCFiles.numbers
    let names = parts.flatMap(XVCFiles.models)
    precondition(parts.count == 5 && names.count == 16 && Set(names).count == 16)
    precondition(XVCFiles.groups.flatMap { $0 }.reduce(0,{ $0+$1.bytes }) == 2245948269)
    let hybridNames = (0...2).flatMap(XVCUpgrade.names)
    precondition(hybridNames.count == 10 && Set(hybridNames).isSubset(of:Set(names)))
    precondition(Set(names).subtracting(hybridNames) == ["Reference","Head","Layer0","Acoustic","Codes","Wave"])
    precondition(XVCUpgrade.names(3) == ["GTCRN"] && XVCUpgrade.names(4) == ["ECAPA"])
    print("X-VC signal, 5 s, silence, overlap, model count and catalog passed")
}
try testXVC()

func testHybridRecovery() {
    var path = XVCPrecision(hybrid:true)
    precondition(!XVCPrecision.acceptable(reference:0,wave:0.435170,hybrid:true))
    precondition(XVCPrecision.acceptable(reference:0,wave:0.000272,hybrid:false))
    precondition(!XVCPrecision.acceptable(reference:0,wave:.nan,hybrid:true))
    precondition(!XVCPrecision.acceptable(reference:0.01,wave:0,hybrid:true))
    precondition(XVCPrecision.acceptable(reference:0,wave:0.002230,hybrid:true))
    precondition(!XVCPrecision.acceptable(reference:0,wave:0.002230,hybrid:false))
    precondition(XVCProbes.targets.count == 4 && XVCProbes.targets.values.allSatisfy { $0.count == 120 })
    path.recover(["Codes":0.3,"Adapt":0.5,"Fuse":0.5,"Convert":0.5])
    precondition(path.protected == ["Layer1","Layer2"] && path.mixed("Convert"))
    path.recover(["Codes":0.3])
    precondition(path.protected == Set(XVCPrecision.layers))
    var downstream = XVCPrecision(hybrid:true)
    downstream.recover(["Codes":0,"Adapt":0.0007,"Fuse":0.001,"Convert":0.2])
    precondition(downstream.protected == ["Convert"] && downstream.mixed("Layer5"))
    let restored = XVCPrecision(hybrid:true,excluding:Array(downstream.protected))
    precondition(restored.protected == downstream.protected)
    for mask in 0..<1024 {
        let disabled = XVCPrecision.stages.enumerated().compactMap { mask & (1 << $0.offset) != 0 ? $0.element : nil }
        var candidate = XVCPrecision(hybrid:true,excluding:disabled)
        var attempts = 0
        while candidate.hybrid {
            let old = candidate.protected
            candidate.recover(["Codes":attempts == 1 ? 0.2 : 0.0,"Fuse":0.3])
            precondition(candidate.protected.isStrictSuperset(of:old))
            attempts += 1
            precondition(attempts <= 5)
        }
        precondition(!candidate.mixed("Convert") && candidate.title == "FP32")
    }
    print("Strict waveform gates, encoder/decoder isolation and bounded recovery passed")
}

func testIdentityFit() throws {
    typealias Point = XVCFit.Observation
    let base = Point(identity:0.2,contour:0.8,level:0.05)
    let good = Point(identity:0.25,contour:0.79,level:0.05)
    let bad = Point(identity:0.3,contour:0.4,level:0.05)
    let silent = Point(identity:0.3,contour:0.8,level:0)
    precondition(XVCFit.gain([good,good],over:[base,base]) != nil)
    for other in [base,bad,silent] {
        precondition(XVCFit.gain([good,other],over:[base,base]) == nil)
    }
    let prompt = [Float](repeating:1,count:33088)
    let scaled = try XVCFit.adjust(prompt,scale:1.35)
    precondition(scaled.prefix(192).allSatisfy { $0 == 1.35 } && scaled.dropFirst(192).allSatisfy { $0 == 1 })
    precondition((try? XVCFit.adjust(prompt,scale:2)) == nil)
    precondition(XVCFit.candidates(scores:[1,0.8,0.9],vectors:[[1,0],[1,0],[0,1]],baseline:0) == [0,1])
    precondition(XVCFit.windows([Float](repeating:0,count:160000)).isEmpty)
    let windows = XVCFit.windows((0..<80000).map { Float(sin(Double($0)*0.04)*0.2) })
    precondition(windows.count == 2 && windows[0]+38400 <= windows[1] && windows[1]+38400 <= 80000)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let entry = XVCFit(samples:["Ref-1.wav"],segment:2,scale:1.15,strength:0,vad:false)
    try XVCFit.save([entry],to:file)
    let restored = try XVCFit.read(file)
    precondition(restored == [entry])
    try XVCFit.save([],to:file)
    precondition(!FileManager.default.fileExists(atPath:file.path))
    print("Conditioning isolation, timing, outlier rejection and recipe lifecycle passed")
}
testHybridRecovery()
try testIdentityFit()
