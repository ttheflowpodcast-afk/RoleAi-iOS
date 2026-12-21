func checkVoiceReview() throws {
    let paths = ["a","b","c"].map { URL(fileURLWithPath:"/"+$0) }
    let full = [Float](repeating:0.25,count:80_000)
    let quiet = [Float](repeating:0,count:80_000)
    let vector = [Float(1)] + [Float](repeating:0,count:255)
    let other = [Float(0),1] + [Float](repeating:0,count:254)
    let a = try VoiceReview.scan(url:paths[0],pcm:full) { _ in vector }
    let b = try VoiceReview.scan(url:paths[1],pcm:full) { _ in vector }
    let c = try VoiceReview.scan(url:paths[2],pcm:full) { _ in other }
    let silent = try VoiceReview.scan(url:paths[1],pcm:quiet) { _ in fatalError("silence") }
    precondition(a.vectors.count == 2 && a.activity == 5 && silent.vectors.isEmpty)
    do {
        _ = try VoiceReview.combine([silent])
        fatalError("Silent reference accepted")
    } catch is Issue {}
    let same = try VoiceReview.combine([a,b])
    precondition(!same.canWeight && !same.clips.contains(where:{ $0.check }))
    let conflict = try VoiceReview.combine([a,c])
    precondition(!conflict.canWeight && conflict.clips.allSatisfy { $0.check })
    let review = try VoiceReview.combine([a,b,c])
    precondition(review.canWeight && review.clips.map { $0.check } == [false,false,true])
    let costs = review.costs[paths[2]]!
    precondition(costs.allSatisfy { $0 > 0 && $0 <= 0.025 })
    let clean = try ReferencePath.analyze(full,clip:2)
    let weighted = try ReferencePath.analyze(full,clip:2,emphasis:costs)
    precondition(clean[0]!.penalty == 0 && weighted[0]!.penalty > 0)
    let irregular = try VoiceReview.scan(url:paths[0],pcm:full + [Float](repeating:1,count:16123)) { x in
        precondition(x.count == 48000)
        return vector
    }
    precondition(irregular.clipping && irregular.seconds == 7)
    for invalid in [[Float](),[Float](repeating:0,count:256),[Float](repeating:.nan,count:256)] {
        do { _ = try VoiceReview.normalized(invalid); fatalError("Invalid vector") } catch is Issue {}
    }
    print("VoiceReview: duration, silence, clipping, conflict, ranking, tail and nonfinite checks passed")
}
try checkVoiceReview()
