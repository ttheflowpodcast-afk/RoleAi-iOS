import Dispatch

@main struct DubRunTests {
    static func main() async throws {
        try await testModelGate()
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
