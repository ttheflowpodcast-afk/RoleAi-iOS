import Foundation

// Keep a short utterance in one WavLM pass when it fits. For longer
// clips, shift end windows inward without changing the frame time grid.
struct ReferenceSpan {
    let range: Range<Int>
    let first: Int

    static func plan(_ samples: Int, layout: ConversionLayout) -> [ReferenceSpan] {
        if layout == .focus { return plan(samples,layout:.studio) }
        let total = samples/320
        let capacity = layout.encoderFrames
        if layout == .pro && total <= capacity-20 {
            return [ReferenceSpan(range: 0..<total,first:(capacity-total)/2)]
        }
        let width = layout.step/320
        return stride(from:0,to:total,by:width).map { start in
            var first = layout.margin/320
            if layout == .pro && total >= capacity {
                let origin = min(total-capacity+8,max(-8,start-first))
                first = start-origin
            }
            return ReferenceSpan(range:start..<min(total,start+width),first:first)
        }
    }

    func window(_ samples: [Float], layout: ConversionLayout) -> [Float] {
        let origin = (range.lowerBound-first)*320
        let left = max(0,origin)
        let right = min(samples.count,origin+layout.length)
        var pcm = [Float](repeating:0,count:layout.length)
        let start = left-origin
        pcm.replaceSubrange(start..<(start+right-left),with:samples[left..<right])
        return pcm
    }
}
