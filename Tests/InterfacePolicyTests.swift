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
        precondition(lens.size == CGSize(width:64,height:40))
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
