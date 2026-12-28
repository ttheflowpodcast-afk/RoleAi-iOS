import Foundation

enum StudioAppearance: String {
    case system, light, dark

    // The launch screen and introduction always use the device's current traits.
    static func window(completed: Bool, preference: String) -> Self {
        guard completed else { return .system }
        return Self(rawValue: preference) ?? .system
    }
}

/// Physical coordinates shared by the main dock and the music mode selector.
/// Mirror the logical order exactly once, independent of SwiftUI layout.
struct LensTrack: Equatable {
    let count:Int
    let stride:CGFloat
    static let dock = LensTrack(count:3,stride:86)
    var width:CGFloat { CGFloat(count)*stride }
    var height:CGFloat { count == 2 ? 48 : 56 }
    var restingWidth:CGFloat { count == 2 ? stride-6 : 64 }

    func center(_ index:Int,rtl:Bool) -> CGFloat {
        let position = (CGFloat(index)+0.5)*stride
        return rtl ? width-position : position
    }

    func clamp(_ x:CGFloat) -> CGFloat { min(width-stride/2,max(stride/2,x)) }

    func nearest(_ x:CGFloat,rtl:Bool) -> Int {
        let index = Int(clamp(x)/stride)
        return rtl ? count-1-index : index
    }
}

struct DockPosition {
    static let stride = LensTrack.dock.stride
    static let width = LensTrack.dock.width

    static func slot(page: Int, shortcut: Int) -> Int {
        page == 3 ? 0 : page == shortcut ? 1 : 2
    }

    static func center(slot:Int,rtl:Bool) -> CGFloat { LensTrack.dock.center(slot,rtl:rtl) }
    static func clamp(_ x:CGFloat) -> CGFloat { LensTrack.dock.clamp(x) }
    static func nearest(_ x:CGFloat,rtl:Bool) -> Int { LensTrack.dock.nearest(x,rtl:rtl) }
}

struct DockMotion {
    private(set) var x: CGFloat
    private(set) var lift: CGFloat = 0
    private(set) var stretch: CGFloat = 0
    private(set) var wake: CGFloat = 0
    private var wakeVelocity: CGFloat = 0
    private(set) var tracking = false
    private(set) var target: CGFloat
    private var origin: CGFloat = 0
    private var velocity: CGFloat = 0
    private var liftVelocity: CGFloat = 0
    private var flight: CGFloat = 0
    private var speed: CGFloat = 0
    private var contact: CGFloat = 0

    let track:LensTrack

    init(at center:CGFloat,track:LensTrack = .dock) {
        self.track = track
        x = center
        target = center
    }

    // Keep the leading edge close to the finger. Most elongation trails
    // the gesture, then flows through the center on reversal.
    var opticalCenter: CGFloat { x - 4.5 * wake }

    var size: CGSize {
        CGSize(width:track.restingWidth + (track.count == 2 ? 9 : 17)*lift + 18*stretch,
               height:40 + (track.height-32)*lift - 5*stretch)
    }

    private func resist(_ value: CGFloat) -> CGFloat {
        let limit = track.clamp(value)
        let delta = value - limit
        return limit + delta / (1 + abs(delta)/9)
    }

    mutating func press(at location: CGFloat) {
        // Regrab the visible lens, even halfway through a previous release.
        let slot = track.nearest(location,rtl:false)
        let center = track.center(slot,rtl:false)
        origin = abs(x-location) <= size.width/2 + 4 ? x : center
        tracking = true
        target = origin
        flight = x - origin
        if flight == 0 { velocity = 0 }
        contact = 0.10
        speed = 0
    }

    func destination(after dx: CGFloat) -> CGFloat {
        resist(origin + dx)
    }

    mutating func drag(by dx: CGFloat, speed: CGFloat) {
        guard tracking else { return }
        target = destination(after:dx)
        // Only the residual from a distant press is spring-driven. Once caught,
        // each point the finger travels is a point the lens travels.
        // A far press followed immediately by a reversal can otherwise carry
        // residual travel off the end of the bar.
        let edge = track.stride/2-15
        let bounded = min(track.width-edge,max(edge,target+flight))
        if bounded != target+flight { flight = bounded-target; velocity = 0 }
        x = bounded
        self.speed = min(1400,max(-1400,speed))
    }

    mutating func settle(at center: CGFloat, releaseSpeed: CGFloat = 0) {
        if tracking {
            velocity += min(850,max(-850,releaseSpeed))
        } else if target != center {
            contact = 0.10
        }
        tracking = false
        target = center
        flight = x - target
        speed = 0
    }

    // Exact solution to a critically damped spring. Same trajectory on 60
    // and 120 Hz devices, including the first frame after an interruption.
    private static func step(_ distance: inout CGFloat, _ v: inout CGFloat,
                             _ frequency: CGFloat, _ dt: CGFloat) {
        let k = v + frequency * distance
        let decay = exp(-frequency * dt)
        distance = (distance + k * dt) * decay
        v = (v - frequency * k * dt) * decay
    }

    @discardableResult
    mutating func advance(_ seconds: CGFloat) -> Bool {
        let dt = min(1/20,max(0,seconds))
        contact = max(0,contact-dt)
        Self.step(&flight,&velocity,29,dt)
        if abs(flight) < 0.02 && abs(velocity) < 1 { flight = 0; velocity = 0 }
        x = target + flight
        let raised = tracking || contact > 0 || abs(flight) > 6
        let goal: CGFloat = raised ? 1 : 0
        var height = lift-goal
        Self.step(&height,&liftVelocity,raised ? 44 : 27,dt)
        if abs(height) < 0.001 && abs(liftVelocity) < 0.04 { height = 0; liftVelocity = 0 }
        lift = min(1,max(0,height+goal))
        let flow = min(1,max(-1,(speed+velocity)/1050)) * lift
        var tail = wake-flow
        Self.step(&tail,&wakeVelocity,42,dt)
        wake = tail + flow
        if abs(wake) < 0.001 && abs(wakeVelocity) < 0.04 && abs(flow) < 0.001 {
            wake = 0
            wakeVelocity = 0
        }
        let tension = abs(flow)
        stretch += (tension-stretch)*(1-exp(-26*dt))
        speed *= exp(-17*dt)
        if stretch < 0.001 && tension < 0.001 { stretch = 0 }
        return flight != 0 || lift != goal || stretch != 0 || wake != 0 || contact > 0
    }
}

/// Quantize the short entry ramp. Once a row is crossing an edge, further
/// scrolling no longer invalidates the mask or its parent view.
struct ScrollFade: Equatable {
    var top:CGFloat = 0
    var bottom:CGFloat = 0
    var topInset:CGFloat = 0
    var bottomInset:CGFloat = 0

    init() {}

    init(offset:CGFloat,content:CGFloat,viewport:CGFloat,upper:CGFloat,lower:CGFloat) {
        let range = content+upper+lower-viewport
        guard range > 1,viewport > 0 else { return }
        let distance = offset+upper
        let ramp = min(24,range/2)
        func strength(_ value:CGFloat) -> CGFloat {
            (min(1,max(0,value/ramp))*16).rounded()/16
        }
        top = strength(distance)
        bottom = strength(range-distance)
        topInset = max(0,upper.rounded())
        bottomInset = max(0,lower.rounded())
    }
}
