@main struct DubRunTests {
    static func main() async throws {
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
