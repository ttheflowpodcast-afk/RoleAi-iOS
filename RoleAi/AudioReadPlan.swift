import Foundation

struct Issue: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

// Track frames actually delivered instead of asking a decoder to read past EOF.
// Compressed containers can round their advertised length to a packet boundary.
struct AudioReadPlan {
    let limit: Int64
    let rate: Double
    private(set) var delivered: Int64 = 0

    init(frames: Int64, rate: Double, reference: Bool, preview: Bool = false) throws {
        guard frames > 0, rate.isFinite, (1...768000).contains(rate) else {
            throw Issue("تعذر تحديد مدة الصوت أو معدل العينات")
        }
        guard preview || reference || Double(frames) / rate <= 301 else {
            throw Issue("مدة المصدر تتجاوز خمس دقائق. يمكنك تشغيله ومشاركته.")
        }
        limit = preview ? min(frames,Int64(rate*6)) : reference ? min(frames, Int64(rate * 300)) : frames
        self.rate = rate
    }

    func request(_ frames: UInt32) -> UInt32 {
        UInt32(min(Int64(frames), max(0, limit - delivered)))
    }

    mutating func accept(_ count: UInt32) throws {
        guard Int64(count) <= limit - delivered else { throw Issue("عدد إطارات غير صالح") }
        delivered += Int64(count)
    }

    var nearEnd: Bool {
        delivered > 0 && limit - delivered <= min(2048, Int64(rate * 0.05))
    }

    func verify(outputCount: Int) throws {
        guard nearEnd, Double(outputCount) + 800 >= Double(delivered) * 16000 / rate else {
            throw Issue("انتهت بيانات الصوت قبل اكتمال المدة. تحقق من اكتمال تنزيل الملف.")
        }
    }

    static func validateDuration(_ seconds: Double, reference: Bool) throws {
        guard seconds.isFinite, seconds >= (reference ? 5.0 : 0.5) else {
            throw Issue(reference ? "اختر عينة مرجعية مدتها 5 ثوانٍ على الأقل." : "مدة الملف أقل من نصف ثانية.")
        }
    }
}
