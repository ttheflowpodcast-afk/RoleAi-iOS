import Darwin
import os
import SwiftUI

struct StudioMemoryReading {
    let footprint: StudioMemory
    let resident: UInt64

    static func current() -> Self? {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS,
              let footprint = StudioMemory(footprint: UInt64(info.phys_footprint),
                                           physical: ProcessInfo.processInfo.physicalMemory) else { return nil }
        return Self(footprint: footprint, resident: UInt64(info.resident_size))
    }
}

struct StudioMemoryMeter: View {
    let arabic: Bool
    let active: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if phase == .active {
            TimelineView(.periodic(from: .now, by: active ? 1 : 5)) { _ in
                meter(StudioMemoryReading.current()?.footprint)
            }
        } else {
            meter(nil)
        }
    }

    private func meter(_ reading: StudioMemory?) -> some View {
        let label = arabic ? "ذاكرة التطبيق" : "App memory"
        let available = Int64(os_proc_available_memory()).formatted(.byteCount(style: .memory))
        let headroom = (arabic ? "متاح للتطبيق الآن" : "Available to app") + " · " + available
        let percent = reading?.fraction.formatted(.percent.precision(.fractionLength(1))) ?? "—"
        let size = reading.map { Int64($0.bytes).formatted(.byteCount(style: .memory)) } ?? "—"
        return VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Label(label, systemImage: "memorychip").fixedSize()
                    ProgressView(value: reading?.fraction ?? 0).progressViewStyle(.linear)
                        .frame(minWidth: 36)
                    Text(size).fixedSize()
                    Text(percent).foregroundStyle(.primary).fontWeight(.semibold).fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                    Text(size + " · " + percent).fontWeight(.semibold)
                }
            }
            if active { Text(headroom).font(.caption2).frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 22)
        .padding(.bottom, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arabic ? "استهلاك التطبيق من ذاكرة الجهاز" : "App share of device memory")
        .accessibilityValue(size + " · " + percent + (active ? " · " + headroom : ""))
    }
}
