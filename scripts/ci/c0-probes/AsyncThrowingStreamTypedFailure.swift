// C0 · Sonda de compilación (SPEC-001-C rev. 3, §15 P7). No forma parte de la app.
// Pregunta: ¿se puede construir un AsyncThrowingStream cuyo Failure sea un error concreto?
// scripts/ci/check-c0-messaging-rules.sh la compila con `swiftc -typecheck` y anota el resultado.
enum ProbeMessagingError: Error { case notAllowed }

func makeTypedStream() -> AsyncThrowingStream<Int, ProbeMessagingError> {
    AsyncThrowingStream<Int, ProbeMessagingError> { continuation in
        continuation.finish()
    }
}
