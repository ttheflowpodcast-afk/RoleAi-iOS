import UIKit
@preconcurrency import BackgroundTasks
import UserNotifications

/// A user-initiated operation owns its request. The scheduler never starts a
/// second copy of the work, even if its launch callback races completion.
@MainActor
final class StudioActivity {
    enum Lane: String, CaseIterable {
        case music, audio
        var identifier: String { (Bundle.main.bundleIdentifier ?? "org.resona.studio.ios") + ".studio." + rawValue }
    }

    private static var active: [Lane:StudioActivity] = [:]
    private static var registered = Set<Lane>()

    static func register() {
        for lane in Lane.allCases {
            let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier:lane.identifier, using:.main) { task in
                MainActor.assumeIsolated {
                    guard let operation = active[lane], let continued = task as? BGContinuedProcessingTask,
                          operation.task == nil else {
                        task.setTaskCompleted(success:false)
                        return
                    }
                    operation.attach(continued)
                }
            }
            if ok { registered.insert(lane) }
        }
    }

    private let lane: Lane
    private let title: String
    private let cancel: @MainActor () -> Void
    private var task: BGContinuedProcessingTask?
    private var fallback = UIBackgroundTaskIdentifier.invalid
    private var submitted = false
    private var done = false
    private var units: Int64 = 0
    private var total: Int64 = 1
    private var subtitle: String
    private var milestone = -1

    init(_ lane: Lane, title: String, cancel: @escaping @MainActor () -> Void) {
        self.lane = lane
        self.title = title
        self.cancel = cancel
        subtitle = Language.chosen.text("Processing")
        guard Self.active[lane] == nil else { return }
        Self.active[lane] = self
        fallback = UIApplication.shared.beginBackgroundTask(withName:lane.identifier) { [weak self] in
            self?.endFallback()
        }
        if Self.registered.contains(lane), UIApplication.shared.applicationState != .background {
            let request = BGContinuedProcessingTaskRequest(identifier:lane.identifier,title:title,subtitle:subtitle)
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
                submitted = true
            } catch {
                // Foreground work and system-managed transfers remain usable.
            }
        }
        if !submitted {
            UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.provisional]) { _,_ in }
        }
    }

    private func attach(_ continued: BGContinuedProcessingTask) {
        task = continued
        continued.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, !self.done else { return }
                self.cancel()
                self.finish(false)
            }
        }
        endFallback()
        refresh()
    }

    private func endFallback() {
        if fallback != .invalid {
            UIApplication.shared.endBackgroundTask(fallback)
            fallback = .invalid
        }
    }

    // Only pass localized operation names, model stages and measured counts.
    // Never expose prompts, user-defined labels, file names or errors.
    func update(_ text: String, completed: Int, of count: Int) {
        guard !done, count > 0 else { return }
        total = Int64(count)
        units = Int64(min(count,max(0,completed)))
        subtitle = text
        refresh()
    }

    func audioStage(_ message: String) {
        guard let component = message.components(separatedBy:" · ").last,
              let stage = StudioProgress(component) else { return }
        let text = Language.chosen.text("Processing")+" · "+stage.label
        if subtitle != text { update(text,completed:stage.completed,of:stage.total) }
    }

    private func refresh() {
        if let task {
            task.progress.totalUnitCount = total
            task.progress.completedUnitCount = units
            task.updateTitle(title,subtitle:subtitle)
        } else if !submitted && UIApplication.shared.applicationState == .background {
            let bucket = Int(units * 4 / total)
            guard bucket > milestone && bucket < 4 else { return }
            milestone = bucket
            notify(subtitle)
        }
    }

    private func notify(_ detail: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = detail
        content.interruptionLevel = .passive
        let request = UNNotificationRequest(identifier:lane.identifier,content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request,withCompletionHandler:nil)
    }

    func finish(_ success: Bool) {
        guard !done else { return }
        done = true
        if Self.active[lane] === self {
            Self.active[lane] = nil
            if let task {
                task.expirationHandler = nil
                if success { task.progress.completedUnitCount = task.progress.totalUnitCount }
                task.setTaskCompleted(success:success)
                self.task = nil
            } else if submitted {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:lane.identifier)
            } else if UIApplication.shared.applicationState == .background {
                notify(Language.chosen.text(success ? "Done" : "Stopped"))
            } else {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[lane.identifier])
            }
        }
        endFallback()
    }
}
