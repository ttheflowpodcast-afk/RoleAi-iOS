import Foundation

enum ClipTimeline {
    static func fraction(_ x: Double, width: Double) -> Double {
        guard width.isFinite, x.isFinite, width > 0 else { return 0 }
        return max(0,min(1,x/width))
    }

    static func isScrub(dx: Double, dy: Double) -> Bool {
        dx.isFinite && dy.isFinite && abs(dx) >= 8 && abs(dx) > abs(dy)*1.25
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e9 else { return "–:––" }
        let value = Int(seconds)
        if value >= 3600 {
            return String(format:"%d:%02d:%02d",value/3600,(value/60)%60,value%60)
        }
        return String(format:"%d:%02d",value/60,value%60)
    }

    static func bucket(_ i:Int, count:Int, total:Int) -> Range<Int> {
        let low = total*i/count
        let high = total*(i+1)/count
        return low..<high
    }
}
