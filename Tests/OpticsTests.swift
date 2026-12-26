for hz in [30,60,120] {
    for frame in 0...hz*13 {
        let scene = Optics(time:Double(frame)/Double(hz))
        precondition((0...1).contains(scene.title))
        precondition((0...1).contains(scene.glass))
        precondition(scene.diameter > 0 && scene.diameter < 3)
        let points = scene.particles()
        precondition(points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.size > 0 && (0..<16).contains($0.index) })
        precondition(zip(points,points.dropFirst()).allSatisfy { $0.depth <= $1.depth })
        if scene.time >= 5 {
            precondition(points.count == 16 && Set(points.map(\.index)).count == 16)
            precondition(scene.reveal == 1 && scene.title == 0)
            precondition(scene.focus.x == 0.5)
        }
    }
}
print("Optical timeline passed at 30, 60 and 120 Hz")
