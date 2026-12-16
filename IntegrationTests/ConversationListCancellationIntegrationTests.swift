import Foundation
import Synchronization
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure
@testable import QSymMessaging

/// I-8 · Prueba de regresión del mismo patrón en la lista de conversaciones
/// (`FirestoreConversationRepository.conversations(of:)`, corrección autorizada por LF’AZ).
///
/// Mismo esquema que `LiveCancellationIntegrationTests`:
/// - B tiene 200 conversaciones con interlocutores ficticios más una real con A, así que cada callback
///   convierte cientos de documentos;
/// - durante toda la prueba se actualiza `createdAt` de una conversación ficticia cada ~100 ms (escritura
///   administrativa en el emulador), así que la lista de B recibe instantáneas continuamente;
/// - 120 ciclos: abrir la lista, esperar la primera entrega y cancelar tras un retardo distinto en cada
///   ciclo (0–79 ms, secuencia fija), en un hilo propio con un vigilante de 15 s que aborta el proceso.
///
/// Al final se comprueba que las retiradas han terminado, que una lista nueva de B contiene exactamente
/// sus 201 conversaciones (sin duplicados ni ajenas) y que la de A contiene solo la suya (aislamiento).
@Suite("I-8 · Lista de conversaciones: cancelación durante la entrega en vivo (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct ConversationListCancellationIntegrationTests {
    static let cycles = 120
    static let synthetic = 200
    static let label = "I-8 regresión · lista"

    private final class Counter: Sendable {
        private let value = Mutex(0)
        func increment() { value.withLock { $0 += 1 } }
        var count: Int { value.withLock { $0 } }
    }

    /// Primera lista que cumple `done`, o la última recibida si pasan `seconds` s.
    static func list(_ repository: FirestoreConversationRepository, of me: QSymID, seconds: Int,
                     until done: @escaping @Sendable ([DirectConversation]) -> Bool) async throws -> [DirectConversation] {
        try await withThrowingTaskGroup(of: [DirectConversation]?.self) { group in
            group.addTask {
                var last: [DirectConversation] = []
                for try await list in repository.conversations(of: me) {
                    last = list
                    if done(list) { break }
                }
                return last
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                return nil
            }
            defer { group.cancelAll() }
            while let result = try await group.next() {
                if let list = result { return list }
                // Plazo agotado: se cancela la lectura y se devuelve lo último recibido.
                group.cancelAll()
            }
            return []
        }
    }

    @Test("Cancelar la lista de conversaciones durante la entrega de instantáneas nunca bloquea; lista completa y aislada")
    func cancelDuringDelivery() async throws {
        let a = try await PersistenceIntegrationTests.peer("i8la", proxied: false)
        let b = try await PersistenceIntegrationTests.peer("i8lb", proxied: false)
        let real = try await PersistenceIntegrationTests.conversation(a, b)

        // 200 conversaciones de B con interlocutores ficticios (campos exactos del esquema).
        let generator = QSymIDGenerator()
        var synthetic: [ConversationID] = []
        var members: [ConversationID: [String]] = [:]
        for _ in 0..<Self.synthetic {
            let partner = try generator.next()
            let (low, high) = try DirectConversationID.ordered(partner, b.id)
            let id = try DirectConversationID.make(partner, b.id)
            synthetic.append(id)
            members[id] = [low.rawValue, high.rawValue]
        }
        let creator = b.id.rawValue
        let start = Date()
        for batch in stride(from: 0, to: synthetic.count, by: 20) {
            let slice = Array(synthetic[batch..<min(batch + 20, synthetic.count)])
            let pairs = slice.map { ($0.rawValue, members[$0] ?? []) }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (offset, pair) in pairs.enumerated() {
                    let createdAt = start.addingTimeInterval(-Double(batch + offset))
                    group.addTask {
                        try await EmulatorAdmin.writeConversation(id: pair.0, members: pair.1, createdBy: creator, createdAt: createdAt)
                    }
                }
                try await group.waitForAll()
            }
        }
        print("EVIDENCIA \(Self.label) · \(Self.synthetic) conversaciones ficticias de B guardadas")

        // Escritura continua: `createdAt` de una conversación ficticia cada ~100 ms.
        let written = Counter()
        let ids = synthetic.map(\.rawValue)
        let writer = Task {
            var n = 0
            while !Task.isCancelled {
                let id = ids[n % ids.count]
                if (try? await EmulatorAdmin.writeConversation(id: id, members: [], createdBy: "", createdAt: Date(), onlyCreatedAt: true)) != nil {
                    written.increment()
                }
                n += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        let repository = FirestoreConversationRepository(services: b.services)
        let me = b.id
        var latencies: [Double] = []
        var deliveries: [Int] = []
        for cycle in 0..<Self.cycles {
            let delivered = Counter()
            let consumer = Task<Void, any Error> {
                for try await _ in repository.conversations(of: me) { delivered.increment() }
            }
            let deadline = ContinuousClock.now + .seconds(20)
            while delivered.count == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            #expect(delivered.count > 0, "Ciclo \(cycle): la lista no entregó nada en 20 s")
            try await Task.sleep(for: .milliseconds((cycle * 37) % 80))
            let latency = await LiveCancellationIntegrationTests.cancelWatched(consumer, cycle: cycle, label: Self.label)
            _ = await consumer.result
            latencies.append(LiveCancellationIntegrationTests.milliseconds(latency))
            deliveries.append(delivered.count)
        }
        writer.cancel()
        _ = await writer.result

        // Todas las retiradas programadas terminan.
        let drained = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let done = DispatchSemaphore(value: 0)
            LiveListenerLifecycle.releaseQueue.async { done.signal() }
            DispatchQueue.global().async { continuation.resume(returning: done.wait(timeout: .now() + 30) == .success) }
        }
        #expect(drained, "Las retiradas de los listeners deben haber terminado")

        // Lista completa de B: sus 201 conversaciones, sin duplicados ni ajenas.
        let expected = Set(synthetic + [real])
        let listB = try await Self.list(repository, of: me, seconds: 30) { Set($0.map(\.id)) == expected }
        #expect(Set(listB.map(\.id)) == expected, "B recibe exactamente sus \(expected.count) conversaciones")
        #expect(listB.count == expected.count, "Sin duplicados en la lista de B")
        #expect(listB.allSatisfy { $0.members.contains(me) }, "Solo conversaciones de B")

        // Aislamiento: A solo ve la suya.
        let aID = a.id
        let listA = try await Self.list(FirestoreConversationRepository(services: a.services), of: aID, seconds: 30) { $0.map(\.id).contains(real) }
        #expect(listA.map(\.id) == [real], "A solo ve su conversación con B")

        let sorted = latencies.sorted()
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        func ms(_ v: Double) -> String { String(format: "%.3f", v) }
        print("EVIDENCIA \(Self.label) · resumen · ciclos=\(Self.cycles) · cancelación ms p50=\(ms(pct(0.5))) p95=\(ms(pct(0.95))) máx=\(ms(sorted.last ?? 0)) · entregas por ciclo mín=\(deliveries.min() ?? 0) máx=\(deliveries.max() ?? 0) · escrituras durante los ciclos=\(written.count) · lista B=\(listB.count)/\(expected.count) · lista A=\(listA.count) · retiradas terminadas=\(drained ? "sí" : "no")")
    }
}
