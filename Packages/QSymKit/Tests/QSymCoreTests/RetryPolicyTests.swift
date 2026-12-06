import Testing
@testable import QSymCore

private struct Transient: Error, Equatable { let n: Int }
private struct Fatal: Error {}

private actor Recorder {
    var sleeps: [Duration] = []
    var calls = 0
    func sleep(_ d: Duration) { sleeps.append(d) }
    func call() -> Int { calls += 1; return calls }
}

@Suite("RetryPolicy")
struct RetryPolicyTests {
    private let policy = RetryPolicy(maxAttempts: 4, baseDelay: .milliseconds(100), multiplier: 2, maxDelay: .milliseconds(300), jitter: 0)

    @Test("Espera progresiva con tope")
    func nominalDelays() {
        #expect(policy.nominalDelay(beforeRetry: 1) == .milliseconds(100))
        #expect(policy.nominalDelay(beforeRetry: 2) == .milliseconds(200))
        #expect(policy.nominalDelay(beforeRetry: 3) == .milliseconds(300)) // 400 → tope 300
        #expect(RetryPolicy.standard.nominalDelay(beforeRetry: 5) == .seconds(8))
    }

    @Test("El jitter queda acotado")
    func jitterBounds() {
        let p = RetryPolicy(maxAttempts: 2, baseDelay: .seconds(1), maxDelay: .seconds(1), jitter: 0.2)
        #expect(p.jittered(.seconds(1), unit: 0) == .milliseconds(800))
        #expect(p.jittered(.seconds(1), unit: 1) == .milliseconds(1200))
    }

    @Test("Reintenta errores transitorios hasta tener éxito")
    func succeedsAfterRetries() async throws {
        let rec = Recorder()
        let value = try await policy.run(
            isRetryable: { (_: Transient) in true },
            sleep: { d in await rec.sleep(d) }
        ) { () async throws(Transient) -> String in
            let n = await rec.call()
            if n < 3 { throw Transient(n: n) }
            return "ok"
        }
        #expect(value == "ok")
        #expect(await rec.calls == 3)
        #expect(await rec.sleeps == [.milliseconds(100), .milliseconds(200)])
    }

    @Test("No reintenta errores no transitorios")
    func stopsOnFatal() async {
        let rec = Recorder()
        await #expect(throws: Fatal.self) {
            try await policy.run(isRetryable: { (_: Fatal) in false }, sleep: { d in await rec.sleep(d) }) { () async throws(Fatal) -> Int in
                _ = await rec.call()
                throw Fatal()
            }
        }
        #expect(await rec.calls == 1)
    }

    @Test("Agota los intentos y propaga el último error")
    func exhausts() async {
        let rec = Recorder()
        await #expect(throws: Transient(n: 4)) {
            try await policy.run(isRetryable: { (_: Transient) in true }, sleep: { d in await rec.sleep(d) }) { () async throws(Transient) -> Int in
                throw Transient(n: await rec.call())
            }
        }
        #expect(await rec.calls == 4)
    }

    @Test("La cancelación detiene los reintentos")
    func cancellation() async {
        let rec = Recorder()
        let task = Task {
            try await policy.run(isRetryable: { (_: Transient) in true }, sleep: { d in
                await rec.sleep(d)
                try await Task.sleep(for: .seconds(30))
            }) { () async throws(Transient) -> Int in
                throw Transient(n: await rec.call())
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let result = await task.result
        guard case .failure(let error) = result else { Issue.record("Debía fallar"); return }
        #expect(error is CancellationError)
        #expect(await rec.calls == 1)
    }
}
