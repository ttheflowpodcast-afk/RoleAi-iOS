import Foundation
#if canImport(LocalAV)
import LocalAV
#endif

public enum DubRemux {
    private final class Report {
        let progress: @Sendable (Double) -> Void
        init(_ block: @escaping @Sendable (Double) -> Void) { progress = block }
    }

    private static func failure(_ reason: String) -> NSError {
        NSError(domain: "ResonaContainers", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    public static func copy(_ source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        #if canImport(LocalAV)
        let report = Report(progress)
        let result = withExtendedLifetime(report) {
            resona_remux(source.path, destination.path, { time, context in
                if Task.isCancelled { return 1 }
                if let context, time.isFinite, time >= 0 {
                    Unmanaged<Report>.fromOpaque(context).takeUnretainedValue().progress(min(1, time))
                }
                return 0
            }, Unmanaged.passUnretained(report).toOpaque())
        }
        switch result {
        case 0: return
        case 1: throw CancellationError()
        case 2: throw failure("Video codec needs transcoding · الترميز يحتاج إلى تحويل الفيديو")
        case 3: throw failure("Cannot decode the audio track · تعذّر فك ترميز الصوت")
        default: throw failure("Check the container, timing and free space · تحقق من الملف والتوقيت والمساحة")
        }
        #else
        throw failure("This build uses native containers only · هذه النسخة تدعم صيغ النظام فقط")
        #endif
    }
}
