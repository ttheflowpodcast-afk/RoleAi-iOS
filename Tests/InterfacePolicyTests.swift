for choice in ["system","dark","light","","unknown"] {
    precondition(StudioAppearance.window(completed:false,preference:choice) == .system)
}
for choice in ["dark","light","system","light","dark","system"] {
    precondition(StudioAppearance.window(completed:true,preference:choice).rawValue == choice)
}
precondition(StudioAppearance.window(completed:true,preference:"unknown") == .system)

for shortcut in [0,1,2,5,6,7] {
    precondition(DockPosition.slot(page:shortcut,shortcut:shortcut) == 1)
    precondition(DockPosition.slot(page:3,shortcut:shortcut) == 0)
    for page in [0,1,2,4,5,6,7] where page != shortcut {
        precondition(DockPosition.slot(page:page,shortcut:shortcut) == 2)
    }
}
for rtl in [true,false] {
    for slot in 0...2 {
        let x = DockPosition.center(slot:slot,rtl:rtl)
        for delta: CGFloat in [-38,0,38] {
            precondition(DockPosition.nearest(x+delta,rtl:rtl) == slot)
        }
    }
    precondition(DockPosition.nearest(-400,rtl:rtl) == (rtl ? 2 : 0))
    precondition(DockPosition.nearest(800,rtl:rtl) == (rtl ? 0 : 2))
    for x in -500...500 {
        let cx = DockPosition.clamp(CGFloat(x))
        precondition((43...215).contains(cx))
        precondition((0...2).contains(DockPosition.nearest(cx,rtl:rtl)))
    }
}
print("Window preferences, shortcut selection, LTR and RTL dock boundaries passed")

for hz: CGFloat in [60,90,120] {
    let dt = 1/hz
    for rtl in [true,false] {
        let home = DockPosition.center(slot:0,rtl:rtl)
        let tools = DockPosition.center(slot:2,rtl:rtl)
        let direction: CGFloat = rtl ? -1 : 1
        var lens = DockMotion(at:home)
        precondition(lens.size.width == 64 && lens.size.height == 40)
        lens.press(at:home+6)
        for i in 0...172 {
            let dx = CGFloat(i)*direction
            lens.drag(by:dx,speed:direction*hz)
            lens.advance(dt)
            precondition(lens.x == home + dx)
        }
        lens.drag(by:direction*500,speed:direction*1500)
        precondition(abs(lens.x-tools) < 9)
        lens.settle(at:tools,releaseSpeed:direction*2000)
        for _ in 0..<Int(hz) { lens.advance(dt) }
        precondition(!lens.advance(dt) && lens.x == tools && lens.lift == 0)
        lens.press(at:home)
        lens.settle(at:home)
        for _ in 0..<Int(hz/15) { lens.advance(dt) }
        precondition(lens.lift > 0.6 && abs(lens.x-tools) > 20 && abs(lens.x-home) > 10)
        let caught = lens.x
        lens.press(at:caught)
        lens.drag(by:direction*6,speed:300)
        precondition(abs(lens.x-caught-direction*6)<0.01)
        lens.settle(at:tools)
        for _ in 0..<Int(hz) { lens.advance(dt) }
        precondition(!lens.advance(dt) && lens.x == tools && lens.stretch == 0)
        lens.press(at:home)
        for _ in 0..<Int(hz) { lens.advance(dt) }
        precondition(!lens.advance(dt) && lens.lift == 1 && lens.x == home)
        lens.settle(at:tools)
        for _ in 0..<Int(hz) { lens.advance(dt) }
        precondition(!lens.advance(dt) && lens.x == tools && lens.lift == 0)
    }
}
print("Dock direct tracking, edge resistance, tap, re-grab, cancellation and idle at 60/90/120 Hz passed")

for hz: CGFloat in [60,90,120] {
    var m = DockMotion(at:129)
    m.press(at:129)
    for i in 1...Int(hz/4) {
        m.drag(by:30,speed:960)
        m.advance((i.isMultiple(of:2) ? 1.4 : 0.6)/hz)
    }
    precondition(m.x == 159 && m.opticalCenter < m.x && m.size.width > 78)
    let tail = m.wake
    m.drag(by:28,speed:-1000)
    precondition(m.wake == tail && m.x == 157)
    for _ in 0..<Int(hz/5) {
        m.drag(by:-25,speed:-960)
        m.advance(1/hz)
    }
    precondition(m.x == 104 && m.opticalCenter > m.x)
    m.settle(at:129)
    for _ in 0..<Int(hz) { m.advance(1/hz) }
    precondition(!m.advance(1/hz) && m.opticalCenter == 129 && m.wake == 0 && m.stretch == 0)
}
print("Asymmetric flow, variable frame times, reversal and optical rest passed")

for hz:CGFloat in [60,90,120] {
    for rtl in [false,true] {
        for width:CGFloat in [88,180,232] {
            let track = LensTrack(count:2,stride:width/2)
            let home = track.center(0,rtl:rtl)
            let nodes = track.center(1,rtl:rtl)
            let direction:CGFloat = rtl ? -1 : 1
            precondition(track.nearest(home,rtl:rtl) == 0 && track.nearest(nodes,rtl:rtl) == 1)
            var mode = DockMotion(at:home,track:track)
            mode.press(at:home)
            mode.drag(by:(nodes-home)*0.56,speed:direction*550)
            precondition(track.nearest(mode.target,rtl:rtl) == 1)
            for _ in 0..<Int(hz/4) { mode.advance(1/hz) }
            precondition(mode.size.height > track.height)
            let captured = mode.x
            mode.settle(at:nodes,releaseSpeed:direction*450)
            precondition(mode.x == captured)
            for fraction:CGFloat in [0.30,0.70] {
                for turn in 0..<5 {
                    for _ in 0..<Int(hz*0.28*fraction) { mode.advance(1/hz) }
                    let interrupted = mode.x
                    let target = turn.isMultiple(of:2) ? home : nodes
                    mode.press(at:target)
                    mode.drag(by:0,speed:0)
                    precondition(abs(mode.x-interrupted) < 0.001)
                    mode.settle(at:target)
                }
            }
            for _ in 0..<Int(hz) { mode.advance(1/hz) }
            precondition(mode.x == home && !mode.advance(1/hz))
            mode.press(at:home)
            mode.drag(by:direction*500,speed:1500)
            precondition(abs(mode.target-nodes) < 9)
            mode.settle(at:home)
            for _ in 0..<Int(hz) { mode.advance(1/hz) }
            precondition(mode.x == home && mode.lift == 0 && mode.wake == 0)
        }
    }
}
print("Music lens: LTR/RTL, resize, interrupted taps, drag, cancellation and rest passed")

for length:CGFloat in [601,620,1600] {
    let range = length-600
    let start = ScrollFade(offset:-80,content:length,viewport:740,upper:80,lower:60)
    let middle = ScrollFade(offset:range/2-80,content:length,viewport:740,upper:80,lower:60)
    let end = ScrollFade(offset:range-80,content:length,viewport:740,upper:80,lower:60)
    if range <= 1 {
        precondition(start == ScrollFade() && middle == start && end == start)
    } else {
        precondition(start.top == 0 && start.bottom == 1)
        precondition(middle.top == 1 && middle.bottom == 1)
        precondition(end.top == 1 && end.bottom == 0)
    }
}
precondition(ScrollFade(offset:-120,content:1300,viewport:640,upper:88,lower:46).top == 0)
precondition(ScrollFade(offset:910,content:1300,viewport:640,upper:88,lower:46).bottom == 0)
print("Inset-aware scroll fades, short pages and overscroll passed")

var lastOpacity:CGFloat = 0
for point in 1...96 {
    let distance = CGFloat(point)/4
    let rising = ScrollFade(offset:distance-60,content:1000,viewport:640,upper:60,lower:88)
    let falling = ScrollFade(offset:1000+88-640-distance,content:1000,viewport:640,upper:60,lower:88)
    precondition(rising.top > lastOpacity && rising.top <= 1)
    precondition(abs(falling.bottom-rising.top) < 0.0001)
    lastOpacity = rising.top
}
print("Continuous drawer fade across fractional scroll positions passed")
