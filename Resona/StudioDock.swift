import SwiftUI
import UIKit
import Combine

/// Keep the display clock local to the dock. It sleeps when the finger rests,
/// and is invalidated as soon as the lens has returned to its idle shape.
@MainActor
private final class DockAnimator: NSObject, ObservableObject {
    @Published private(set) var motion = DockMotion(at:0)
    private var display: CADisplayLink?
    private var timestamp: CFTimeInterval = 0

    func reset(_ x:CGFloat,track:LensTrack) {
        stop()
        motion = DockMotion(at:x,track:track)
    }

    func move(start: CGFloat, translation: CGFloat, velocity: CGFloat) {
        var next = motion
        if !next.tracking { next.press(at:start) }
        next.drag(by:translation,speed:velocity)
        motion = next
        run()
    }

    func release(to x: CGFloat, speed: CGFloat = 0) {
        if !motion.tracking && motion.target == x { return }
        motion.settle(at:x,releaseSpeed:speed)
        run()
    }

    private func run() {
        guard display == nil else { return }
        timestamp = CACurrentMediaTime()
        let link = CADisplayLink(target:self,selector:#selector(tick(_:)))
        display = link
        link.add(to:.main,forMode:.common)
    }

    private func stop() {
        display?.invalidate()
        display = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        var next = motion
        let active = next.advance(CGFloat(link.targetTimestamp-timestamp))
        timestamp = link.targetTimestamp
        motion = next
        if !active { stop() }
    }
}

struct StudioDock: View {
    let page: Int
    let language: Language
    let go: (Int) -> Void
    @AppStorage("StudioShortcut") private var shortcut = 5
    private var middle: ToolItem {
        ToolItem.all.first { $0.id == shortcut && $0.id != 3 } ?? ToolItem.all[1]
    }
    private var ids: [Int] { [3,middle.id,4] }
    private var current: Int { DockPosition.slot(page:page,shortcut:middle.id) }
    var body: some View {
        LiquidSwitcher(track:.dock,current:current,rtl:language.arabic,
                       title:{ language.text($0 == 0 ? "Home" : $0 == 2 ? "Tools" : middle.title) },
                       select:{ if ids[$0] != page { go(ids[$0]) } },glyph:icon)
    }

    private func icon(_ slot:Int,_ strength:CGFloat) -> some View {
        let id = ids[slot]
        return Group {
            if id == 3 || id == 4 || id == 5 {
                let mark = id == 3 ? "house" : id == 4 ? "grid" : "waveform"
                StudioMark(name:mark,size:22,emphasis:strength)
            } else {
                Image(systemName:middle.symbol).font(.system(size:20,weight:.medium))
            }
        }
    }
}

/// The single animated surface lives independently from both page trees.
/// Labels keep fixed frames even when the selection changes during a drag.
struct LiquidSwitcher<Glyph:View>: View {
    let track:LensTrack
    let current:Int
    let rtl:Bool
    let title:(Int)->String
    let select:(Int)->Void
    let glyph:(Int,CGFloat)->Glyph
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    @StateObject private var animator = DockAnimator()
    @GestureState private var touching = false
    @State private var hover: Int?
    @State private var grab: CGFloat?
    private var height:CGFloat { track.height }

    private func center(_ slot: Int) -> CGFloat {
        track.center(slot,rtl:rtl)
    }
    private func nearest(_ x: CGFloat) -> Int {
        track.nearest(x,rtl:rtl)
    }

    private func commit(_ slot: Int, speed: CGFloat = 0) {
        hover = nil
        grab = nil
        if reduced { animator.reset(center(slot),track:track) }
        else { animator.release(to:center(slot),speed:speed) }
        select(slot)
    }

    private func reset() {
        hover = nil
        grab = nil
        animator.reset(center(current),track:track)
    }

    private func cancel() {
        guard grab != nil else { return }
        hover = nil
        grab = nil
        if reduced { animator.reset(center(current),track:track) }
        else { animator.release(to:center(current)) }
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.local)
            .updating($touching) { _,state,_ in state = true }
            .onChanged { value in
                let start = value.startLocation.x
                if grab == nil {
                    grab = center(nearest(start))
                    hover = nearest(start)
                    if hover == current { Touch.tap(0.22) }
                }
                if !reduced {
                    animator.move(start:start,translation:value.translation.width,velocity:value.velocity.width)
                }
                let x = reduced ? (grab ?? start) + value.translation.width : animator.motion.target
                // A small dead band prevents haptic chatter at a midpoint.
                if let previous = hover, nearest(x) != previous,
                   abs(x-center(previous)) > track.stride/2+3 {
                    hover = nearest(x)
                    Touch.tap(0.28)
                }
            }
            .onEnded { value in
                guard let anchor = grab else { return }
                let point = value.location
                guard (-24...height+24).contains(point.y),
                      (-44...track.width+44).contains(point.x) else { cancel(); return }
                let dx = value.translation.width
                if abs(dx) < 4 {
                    commit(nearest(anchor))
                } else {
                    let last = reduced ? anchor + dx : animator.motion.destination(after:dx)
                    commit(nearest(last),speed:value.velocity.width)
                }
            }
    }

    private func icon(_ slot:Int,x:CGFloat) -> some View {
        let proximity = min(1,max(0,(track.stride/2+10-abs(x-center(slot)))/20))
        let strength = proximity*proximity*(3-2*proximity)
        return glyph(slot,strength)
            .foregroundStyle(Color.primary)
            .opacity(0.59+0.41*strength)
            .frame(width:track.stride,height:height)
    }

    private func lens(_ frame: DockMotion) -> some View {
        let lift = frame.lift
        return ZStack {
            Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.075))
                .opacity(solid ? 1 : 1-lift)
            if !solid && lift > 0 {
                // The native material must never sample the foreground glyphs.
                Color.clear.glassEffect(.clear,in:Capsule())
                    .shadow(color:.black.opacity(scheme == .dark ? 0.25 : 0.09),radius:4,y:2)
                    .opacity(lift)
            }
        }
        .frame(width:frame.size.width,height:frame.size.height)
        .position(x:frame.opticalCenter,y:height/2)
    }

    private var slots: [Int] { rtl ? Array((0..<track.count).reversed()) : Array(0..<track.count) }

    var body: some View {
        let frame = reduced || animator.motion.x == 0 || animator.motion.track != track
            ? DockMotion(at:center(hover ?? current),track:track) : animator.motion
        ZStack {
            if solid {
                Capsule().fill(Color(uiColor:.secondarySystemBackground))
            } else {
                Color.clear.glassEffect(.regular,in:Capsule())
            }
            lens(frame)
            HStack(spacing:0) {
                ForEach(slots,id:\.self) { slot in
                    icon(slot,x:frame.opticalCenter)
                }
            }
            .layerEffect(ShaderLibrary.resonaLens(
                .float2(Float(frame.opticalCenter),Float(height/2)),
                .float2(Float(frame.size.width/2),Float(frame.size.height/2)),
                .float(Float(frame.lift)),.float(Float(frame.wake)),.float(scheme == .dark ? 1 : 0)),
                maxSampleOffset:CGSize(width:9,height:9),
                isEnabled:!solid && frame.lift > 0)
        }
        .frame(width:track.width,height:height)
        .contentShape(Rectangle())
        .transaction { $0.animation = nil }
        .gesture(slide)
        .accessibilityRepresentation {
            HStack(spacing:0) {
                ForEach(slots,id:\.self) { slot in
                    Button(title(slot)) { commit(slot) }
                        .frame(width:track.stride,height:height)
                        .accessibilityAddTraits(slot == current ? .isSelected : [])
                }
            }
        }
        .environment(\.layoutDirection,.leftToRight)
        .onAppear { reset() }
        .onDisappear { reset() }
        .onChange(of:touching) { _,down in if !down { cancel() } }
        .onChange(of:scene) { _,phase in if phase != .active { reset() } }
        .onChange(of:reduced) { _,_ in reset() }
        .onChange(of:track) { _,_ in reset() }
        .onChange(of:rtl) { _,_ in reset() }
        .onChange(of:current) { _,slot in
            if reduced || grab != nil { reset() } else { animator.release(to:center(slot)) }
        }
    }
}
