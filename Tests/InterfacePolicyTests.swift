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
        precondition((39...195).contains(cx))
        precondition((0...2).contains(DockPosition.nearest(cx,rtl:rtl)))
    }
}
print("Window preferences, shortcut selection, LTR and RTL dock boundaries passed")
