import Combine
import SwiftUI
import UIKit

/// Keep the displayed location available when a gesture catches a moving panel.
@MainActor
final class DrawerMotion: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    private var display: CADisplayLink?
    private var origin: CGFloat = 0
    private var speed: CGFloat = 0
    private var target: CGFloat = 0
    private var start: Double = 0
    private(set) var tracking = false

    func drag(_ amount: CGFloat) {
        if !tracking {
            invalidate()
            tracking = true
            origin = progress
        }
        progress = min(1,max(0,origin+amount))
    }

    func settle(_ open: Bool, velocity: CGFloat, reduced: Bool) {
        invalidate()
        target = open ? 1 : 0
        if reduced || progress == target { progress = target; return }
        origin = progress
        speed = min(6,max(-6,velocity))
        start = CACurrentMediaTime()
        let link = CADisplayLink(target:self,selector:#selector(step(_:)))
        display = link
        link.add(to:.main,forMode:.common)
    }

    @objc private func step(_ link: CADisplayLink) {
        let t = max(0,link.targetTimestamp-start)
        let offset = origin-target
        let amount = (offset + (speed+18*offset)*t)*exp(-18*t)
        if t > 0.54 || (abs(amount)<0.001 && t > 0.12) {
            progress = target
            invalidate()
        } else { progress = min(1,max(0,target+amount)) }
    }

    func invalidate() {
        display?.invalidate()
        display = nil
        tracking = false
    }
}
