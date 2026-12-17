import FirebaseFirestore
import Foundation
import Synchronization
@testable import QSymInfrastructure

/// I-21 (propuesta) · Retirada de una escucha en vivo, seguida por fases y con un límite global.
///
/// `LiveListenerLifecycle` retira los listeners en una cola serie, fuera del hilo que cancela (I-8). Por eso
/// «cancelada» no significa «retirada». Cada fase dice exactamente qué se ha comprobado:
///
/// | Fase | Qué se comprueba | Tipo |
/// | --- | --- | --- |
/// | `requested` | `cancel()` ha vuelto | Observada |
/// | `consumerEnded` | la tarea consumidora ha terminado | Observada |
/// | `handedToSDK` | un bloque encolado después en `releaseQueue` se ha ejecutado: `remove()` ya volvió | Observada |
/// | `processedInferred` | una operación posterior ha pasado por la cola interna de Firestore | **Inferida** |
///
/// La última no se puede observar con la API pública. Se deduce de que la cola interna del SDK 13.2.0 es serie y
/// `remove()` encola en ella la baja antes que la operación posterior (`FirestoreClient::RemoveListener`).
enum ListenerRemovalPhase: Int, CaseIterable, Sendable {
    case requested, consumerEnded, handedToSDK, processedInferred

    var label: String {
        switch self {
        case .requested: "solicitada"
        case .consumerEnded: "consumidor terminado"
        case .handedToSDK: "entregada al SDK"
        case .processedInferred: "procesada (inferida)"
        }
    }
}

struct ListenerRemovalReport: Sendable, CustomStringConvertible {
    /// Milisegundos desde el inicio en que se alcanzó cada fase. Una fase ausente NO se ha comprobado.
    let reached: [ListenerRemovalPhase: Int]
    let timedOut: Bool
    let elapsedMs: Int

    func has(_ phase: ListenerRemovalPhase) -> Bool { reached[phase] != nil }
    var last: ListenerRemovalPhase? { reached.keys.max { $0.rawValue < $1.rawValue } }

    var description: String {
        let phases = ListenerRemovalPhase.allCases.map { phase in
            "\(phase.label)=\(reached[phase].map { "\($0) ms" } ?? "sin comprobar")"
        }
        return phases.joined(separator: " · ") + " · límite agotado=\(timedOut ? "sí" : "no") · total=\(elapsedMs) ms"
    }
}

/// Estado de una retirada. La continuación se reanuda UNA vez: al completar la última fase o al vencer el límite.
///
/// El plazo es un instante absoluto de reloj monotónico, fijado al empezar. Cada fase se compara con él ANTES de
/// aceptarse: si el temporizador se retrasa (p. ej. con la máquina saturada), una respuesta fuera de plazo se
/// trata como vencida, no como favorable. Lo que llegue después no cambia el informe.
private final class ListenerRemovalTracker: Sendable {
    private struct State {
        var reached: [ListenerRemovalPhase: Int] = [:]
        var continuation: CheckedContinuation<ListenerRemovalReport, Never>?
        var finished = false
    }

    private let start: ContinuousClock.Instant
    private let deadline: ContinuousClock.Instant
    private let state = Mutex(State())

    init(limit: Duration) {
        start = ContinuousClock.now
        deadline = start + limit
    }

    func arm(_ continuation: CheckedContinuation<ListenerRemovalReport, Never>) {
        state.withLock { $0.continuation = continuation }
    }

    /// `false`: la retirada ya había terminado o vencido; quien llama no debe seguir.
    @discardableResult
    func reach(_ phase: ListenerRemovalPhase) -> Bool {
        finish(adding: phase, expired: false)
    }

    func expire() { _ = finish(adding: nil, expired: true) }

    private func finish(adding phase: ListenerRemovalPhase?, expired timer: Bool) -> Bool {
        let (accepted, continuation, report) = state.withLock { state -> (Bool, CheckedContinuation<ListenerRemovalReport, Never>?, ListenerRemovalReport?) in
            guard !state.finished else { return (false, nil, nil) }
            // La hora se toma dentro del cerrojo: el orden de las fases y el plazo se deciden a la vez.
            let instant = ContinuousClock.now
            let now = i3Milliseconds(instant - start)
            let expired = timer || instant >= deadline
            if let phase, !expired { state.reached[phase] = now }
            guard expired || phase == .processedInferred else { return (true, nil, nil) }
            state.finished = true
            let continuation = state.continuation
            state.continuation = nil
            return (!expired, continuation, ListenerRemovalReport(reached: state.reached, timedOut: expired, elapsedMs: now))
        }
        if let continuation, let report { continuation.resume(returning: report) }
        return accepted
    }
}

enum ListenerRemoval {
    /// Límite de la operación COMPLETA: cancelación, fin del consumidor, entrega al SDK y proceso inferido.
    static let limit: Duration = .seconds(30)

    /// Ejecuta la retirada y vuelve siempre, como muy tarde al vencer `limit`.
    ///
    /// - El plazo empieza a contar antes de cancelar y vive en su propia cola.
    /// - `cancel` corre en un hilo propio: si se bloqueara (I-8), el límite seguiría venciendo.
    /// - `consumerEnd` se espera en una tarea suelta. No se usa un grupo de tareas: un grupo no vuelve hasta
    ///   que acaban todas sus hijas y `Task.value` no atiende a la cancelación, así que el límite no actuaría.
    /// Si vence, lo pendiente queda abandonado: la prueba debe fallar, no continuar.
    /// `timerDelay` (solo casos negativos) simula un temporizador que llega tarde.
    static func run(
        limit: Duration = ListenerRemoval.limit,
        timerDelay: Duration = .zero,
        releaseQueue: DispatchQueue = LiveListenerLifecycle.releaseQueue,
        cancel: @escaping @Sendable () -> Void,
        consumerEnd: @escaping @Sendable () async -> Void,
        sdkBarrier: @escaping @Sendable (_ passed: @escaping @Sendable () -> Void) -> Void
    ) async -> ListenerRemovalReport {
        let tracker = ListenerRemovalTracker(limit: limit)
        let timer = DispatchQueue(label: "qsym.tests.listener-removal.deadline", qos: .userInitiated)
        return await withCheckedContinuation { (continuation: CheckedContinuation<ListenerRemovalReport, Never>) in
            tracker.arm(continuation)
            timer.asyncAfter(deadline: .now() + .milliseconds(i3Milliseconds(limit + timerDelay))) { tracker.expire() }
            Thread.detachNewThread {
                cancel()
                guard tracker.reach(.requested) else { return }
                Task.detached {
                    await consumerEnd()
                    guard tracker.reach(.consumerEnded) else { return }
                    releaseQueue.async {
                        guard tracker.reach(.handedToSDK) else { return }
                        sdkBarrier { tracker.reach(.processedInferred) }
                    }
                }
            }
        }
    }

    /// Operación que pasa por la cola interna de Firestore. Sin escrituras pendientes, el SDK responde
    /// enseguida y sin red (`SyncEngine::RegisterPendingWritesCallback`). Si responde con un error, la fase
    /// no se da por alcanzada.
    static func firestoreBarrier(_ services: FirebaseServices) -> @Sendable (@escaping @Sendable () -> Void) -> Void {
        { passed in
            services.firestore.waitForPendingWrites { error in
                if error == nil { passed() }
            }
        }
    }
}
