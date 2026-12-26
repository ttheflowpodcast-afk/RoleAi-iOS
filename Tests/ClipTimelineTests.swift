precondition(ClipTimeline.time(0) == "0:00")
precondition(ClipTimeline.time(59.99) == "0:59")
precondition(ClipTimeline.time(7234) == "2:00:34")
precondition(ClipTimeline.time(.infinity) == "–:––")
precondition(ClipTimeline.fraction(-3,width:200) == 0)
precondition(ClipTimeline.fraction(100,width:200) == 0.5)
precondition(ClipTimeline.fraction(310,width:200) == 1)
precondition(ClipTimeline.fraction(5,width:0) == 0)
for frames in [1,107,108,109,80_000,13_230_001] {
    var cursor = 0
    for i in 0..<108 {
        let range = ClipTimeline.bucket(i,count:108,total:frames)
        precondition(range.lowerBound == cursor)
        cursor = range.upperBound
    }
    precondition(cursor == frames)
}
print("Clip timeline, seek boundaries and waveform coverage passed")
precondition(!ClipTimeline.isScrub(dx:0,dy:70))
precondition(!ClipTimeline.isScrub(dx:-6,dy:0))
precondition(!ClipTimeline.isScrub(dx:30,dy:-32))
precondition(ClipTimeline.isScrub(dx:31,dy:-10))
precondition(ClipTimeline.isScrub(dx:-31,dy:10))
print("Horizontal scrub and vertical scroll separation passed")
