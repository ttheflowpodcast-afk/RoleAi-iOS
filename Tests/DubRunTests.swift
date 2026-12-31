import Foundation
import Dispatch

@main struct DubRunTests {
    static func main() async throws {
        try await testModelGate()
        try await testStorageOnRetry()
        let window = DubWindow()
        precondition(window.accept(1) {} == nil)
        window.stop()
        let allowed = await Task.detached { window.accept(2) { fatalError("Late callback") } }.value
        precondition(allowed == false)
        let status = DubUpdate("Model", preview: "private", loading: true)
        precondition(status.label == "Loading · Model" && status.fraction == nil && DubUpdate("Load", 0).label == "Load")
        precondition(!DubUpdate("ASR", 0.0001, preview: "private").label.contains("private"))
        let value = try await DubRun<Int>.perform(timeout: .milliseconds(200), report: { _ in }) { update in
            for n in 1...4 {
                try await Task.sleep(for: .milliseconds(64))
                update(DubUpdate("Line \(n)"))
            }
            return 11
        }
        precondition(value == 11)
        do {
            _ = try await DubRun<Int>.perform(timeout: .milliseconds(45), report: { _ in }) { update in
                for _ in 1...12 {
                    update(DubUpdate("Whisper"))
                    try await Task.sleep(for: .milliseconds(10))
                }
                return 1
            }
            fatalError("Repeated identical callbacks kept the job alive")
        } catch let issue as Issue {
            precondition(issue.message.contains("Whisper"))
        }
        let blocked = AsyncStream<Int>.makeStream()
        let ready = AsyncStream<Int>.makeStream()
        let completion = AsyncStream<Int>.makeStream()
        let job = Task {
            try await DubRun<Int>.perform(report: { _ in fatalError("Late delivery") }) { update in
                let native = Task.detached {
                    for await _ in blocked.stream { break }
                }
                ready.continuation.yield(1)
                await native.value
                precondition(Task.isCancelled)
                update(DubUpdate("Late"))
                completion.continuation.yield(1)
                return 2
            }
        }
        for await _ in ready.stream { break }
        job.cancel()
        do { _ = try await job.value; fatalError("Completed a cancelled operation") }
        catch is CancellationError {}
        blocked.continuation.finish()
        for await _ in completion.stream { break }
        for _ in 1...100 {
            let fast = Task { try await DubRun<Int>.perform(report: { _ in }) { _ in 7 } }
            fast.cancel()
            _ = try? await fast.value
        }
        print("Speech watchdog, stalled framework, cancellation races, callback privacy and late completion passed")
    }
}

extension DubRunTests {
    static func testModelGate() async throws {
        let slot = DubWarmSlot<Int>()
        let initial = slot.take("cpu")
        precondition(initial.value == nil)
        slot.store(10, key: "cpu", ticket: initial.ticket)
        precondition(slot.contains("cpu") && !slot.contains("ane"))
        let warm = slot.take("cpu")
        precondition(warm.value == 10 && !slot.contains("cpu"))
        slot.store(20, key: "cpu", ticket: initial.ticket)
        precondition(!slot.contains("cpu"))
        slot.clear()
        slot.store(30, key: "cpu", ticket: warm.ticket)
        precondition(!slot.contains("cpu"))
        let fresh = slot.take("cpu")
        slot.store(40, key: "cpu", ticket: fresh.ticket)
        precondition(slot.take("ane").value == nil)
        let gate = DubModelGate()
        let native = DispatchSemaphore(value: 0)
        let task = Task {
            try await gate.open("TextDecoder", limit: .milliseconds(120)) {
                _ = native.wait(timeout: .now() + 4)
                return 7
            }
        }
        do {
            _ = try await task.value
            fatalError("A blocked component completed")
        } catch DubLoadError.expired(let label, _) {
            precondition(label == "TextDecoder")
        }
        precondition(gate.current == "TextDecoder")
        do {
            _ = try await gate.open("TextDecoder", limit: .seconds(1)) { 2 }
            fatalError("Concurrent load was accepted")
        } catch DubLoadError.busy(let label) { precondition(label == "TextDecoder") }
        do {
            try await gate.waitUntilIdle(limit: .milliseconds(20))
            fatalError("An active model appeared idle")
        } catch DubLoadError.busy(let name) { precondition(name == "TextDecoder") }
        let waiter = Task { try await gate.waitUntilIdle(limit: .seconds(2)) }
        waiter.cancel()
        do { try await waiter.value; fatalError("Cancelled waiter succeeded") }
        catch is CancellationError {}
        native.signal()
        try await gate.waitUntilIdle(limit: .seconds(1))
        let next = try await gate.open("AudioEncoder", limit: .seconds(1)) { 9 }
        precondition(next == 9 && gate.current == nil)
        do {
            _ = try await gate.open("TextDecoder", limit: .seconds(1)) { () throws -> Int in throw Issue("Invalid bundle") }
            fatalError("Model error lost")
        } catch let failure as DubLoadError {
            precondition(DubLoadPolicy.retryOnCPU(failure, alreadyCPU: false))
            precondition(!DubLoadPolicy.retryOnCPU(failure, alreadyCPU: true))
        }
        let cancelled = Task {
            try await gate.open("Qwen", limit: .seconds(1)) {
                _ = native.wait(timeout: .now() + 4)
                return 1
            }
        }
        for _ in 0..<200 where gate.current == nil { try await Task.sleep(for: .milliseconds(5)) }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancelled load completed") }
        catch is CancellationError {}
        precondition(gate.current == "Qwen")
        native.signal()
        precondition(DubLoadPolicy.limit("TextDecoder.mlmodelc") == .seconds(30))
        precondition(!DubLoadPolicy.retryOnCPU(.expired("model",30), alreadyCPU: false))
        precondition(DubLoadPolicy.alternatives(primary: .whisper, omni: true, occupied: false) == [.omni, .apple])
        precondition(DubLoadPolicy.alternatives(primary: .whisper, omni: true, occupied: true) == [.apple])
        precondition(DubLoadPolicy.alternatives(primary: .omni, omni: true, occupied: false) == [.apple])
        precondition(DubLoadPolicy.alternatives(primary: .apple, omni: true, occupied: false).isEmpty)
        print("Bounded native model loads, single-flight exclusion, cancellation and finite recovery routes passed")
    }
}

extension DubRunTests {
    static func testStorageOnRetry() async throws {
        let fm = FileManager.default
        let suite = "StorageTests." + UUID().uuidString
        let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? fm.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let cache = root.appendingPathComponent("Caches")
        let tmp = root.appendingPathComponent("tmp")
        let speech = root.appendingPathComponent("SpeechModels")
        for folder in [cache, tmp, speech] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data(repeating: 1, count: 65536).write(to: speech.appendingPathComponent("weights"))
        let trace = ModelStorageTrace(support: root, cache: cache, temporary: tmp, preferences: defaults)
        let before = trace.snapshot()
        let gate = DubModelGate()
        let bank = DubComponentBank<Int>()
        bank.select("Speech")
        let first = bank.slot("Decoder", family: "Speech")!
        let second = bank.slot("Encoder", family: "Speech")!
        let blocked = DispatchSemaphore(value: 0)
        let decoder = try await gate.component("Decoder", key: "CPU", slot: first, limit: .seconds(2),
                                               trace: trace, retain: { _ in true }) {
            try Data(repeating: 2, count: 16384).write(to: cache.appendingPathComponent("decoder"))
            return 1
        }
        precondition(decoder == 1)
        do {
            _ = try await gate.component("Encoder", key: "CPU", slot: second, limit: .milliseconds(150),
                                         trace: trace, retain: { _ in true }) {
                _ = blocked.wait(timeout: .now() + 4)
                try Data(repeating: 3, count: 8192).write(to: tmp.appendingPathComponent("encoder"))
                return 2
            }
            fatalError("Timeout missing")
        } catch DubLoadError.expired {}
        blocked.signal()
        try await gate.waitUntilIdle(limit: .seconds(2))
        let prepared = trace.snapshot()
        precondition(prepared.change(from: before, in: .speech) == 0)
        precondition((prepared.change(from: before, in: .cache) ?? 0) > 0)
        precondition((prepared.change(from: before, in: .temporary) ?? 0) > 0)
        print("Fixture cold: caches", prepared.change(from: before, in: .cache) ?? -1,
              "tmp", prepared.change(from: before, in: .temporary) ?? -1)
        for run in 1...10 {
            for (name, slot, expected) in [("Decoder", first, 1), ("Encoder", second, 2)] {
                let value = try await gate.component(name, key: "CPU", slot: slot, limit: .seconds(2),
                                                     trace: trace, retain: { _ in true }) {
                    fatalError("Unexpected cold reopen")
                }
                precondition(value == expected)
            }
            let end = trace.snapshot()
            precondition(end.sizes == prepared.sizes && end.total != nil)
            if run == 1 || run == 10 { print("Fixture retry", run, "delta bytes", (end.total ?? 0) - (prepared.total ?? 0)) }
        }
        precondition(trace.entries.filter { $0.outcome == .reused }.count == 20)
        precondition(bank.count(for: "Speech") == 2 && bank.count(for: "Other") == 0)
        let warm = try await gate.component("Decoder", key: "CPU", slot: first, limit: .seconds(2),
                                            trace: trace, minimumFree: Int64.max, retain: { _ in true }) {
            fatalError("Warm lookup opened a bundle")
        }
        precondition(warm == 1)
        do {
            _ = try await gate.component("Cold", key: "CPU", slot: DubWarmSlot<Int>(), limit: .seconds(2),
                                         trace: trace, minimumFree: Int64.max, retain: { _ in true }) {
                fatalError("Storage guard did not run before opening")
            }
            fatalError("No space error")
        } catch let error as ModelStoragePause {
            precondition(error.required == Int64.max && error.available != nil)
        }
        precondition(trace.entries.first?.outcome == .blocked)
        precondition(DubLoadPolicy.openingLimit("TextDecoder.mlmodelc", weightBytes: 1_813_201_716) == .seconds(125))
        let changed = try await gate.component("Encoder", key: "ANE", slot: second, limit: .seconds(2),
                                               trace: trace, retain: { _ in false }) { 9 }
        precondition(changed == 9 && !second.contains("ANE") && first.contains("CPU"))
        bank.select("Proof")
        precondition(!first.contains("CPU") && bank.cached("Decoder") == nil)
        precondition(bank.slot("Block", family: "Speech") == nil)
        do {
            _ = try trace.open("Failing") { () throws -> Int in
                try fm.removeItem(at: tmp.appendingPathComponent("encoder"))
                throw Issue("Native failure")
            }
            fatalError("Failure swallowed")
        } catch is Issue {}
        precondition(trace.entries.first?.outcome == .failed)
        precondition((trace.entries.first?.after?.change(from: prepared, in: .temporary) ?? 0) < 0)
        func checkpoint(_ n: Int64) -> ModelStorageTrace.Snapshot {
            .init(sizes: [.cache: n * ModelStorageTrace.threshold, .temporary: 0], free: nil)
        }
        trace.observe("X", before: checkpoint(0), after: checkpoint(1))
        trace.observe("X", before: checkpoint(0), after: checkpoint(1))
        precondition(trace.paused.isEmpty)
        trace.observe("X", before: checkpoint(1), after: checkpoint(2))
        let reopened = ModelStorageTrace(support: root, cache: cache, temporary: tmp, preferences: defaults)
        precondition(reopened.paused == ["X"] && reopened.entries.isEmpty)
        do {
            try reopened.open("X") { fatalError("Large cold open not blocked") }
        } catch is ModelStoragePause {}
        reopened.resume("X")
        precondition(reopened.paused.isEmpty)
        for n in 1...3 {
            let instance = ModelStorageTrace(support: root, cache: cache, temporary: tmp, preferences: defaults)
            instance.observe("Rebuilt", before: checkpoint(0), after: checkpoint(1))
            precondition(instance.paused == (n == 3 ? ["Rebuilt"] : []))
            if n == 3 {
                instance.resume("Rebuilt")
                instance.observe("Rebuilt", before: checkpoint(0), after: checkpoint(1))
                precondition(instance.paused.isEmpty)
            }
        }
        reopened.observe("Failed", before: checkpoint(0), after: checkpoint(1), failed: true)
        precondition(reopened.paused == ["Failed"])
        do {
            _ = try await gate.component("Native", key: "CPU", slot: nil, limit: .seconds(2),
                                         trace: reopened, retain: { (_: Int) in false }) {
                throw ModelStoragePause(stage: "Native")
            }
            fatalError("Storage pause was lost in the loader")
        } catch is ModelStoragePause {}
        for _ in 1...80 { trace.reuse("RAM") }
        precondition(trace.entries.count == 48)
        print("Late component reuse, storage attribution, failure, configuration changes and growth guard passed")
    }
}
