/// Flujo asíncrono con error TIPADO `MessagingError` (SPEC-001-C §15 P7).
///
/// `AsyncThrowingStream` solo se puede construir con `Failure == any Error` (confirmado en C0 con
/// Swift 6.3.3). Este tipo conserva `MessagingError` en las firmas públicas:
/// `for try await` dentro de `do throws(MessagingError)` recibe el error ya clasificado.
public struct MessagingStream<Element: Sendable>: AsyncSequence, Sendable {
    public typealias Failure = MessagingError
    public typealias Continuation = AsyncStream<Result<Element, MessagingError>>.Continuation

    private let base: AsyncStream<Result<Element, MessagingError>>

    /// Crea el flujo y su continuación. Un `.failure` termina el flujo para el consumidor.
    public static func makeStream(
        bufferingPolicy: Continuation.BufferingPolicy = .unbounded
    ) -> (stream: MessagingStream, continuation: Continuation) {
        let (stream, continuation) = AsyncStream<Result<Element, MessagingError>>.makeStream(bufferingPolicy: bufferingPolicy)
        return (MessagingStream(base: stream), continuation)
    }

    /// Flujo que falla de inmediato.
    public static func failing(_ error: MessagingError) -> MessagingStream {
        let (stream, continuation) = makeStream()
        continuation.yield(.failure(error))
        continuation.finish()
        return stream
    }

    private init(base: AsyncStream<Result<Element, MessagingError>>) { self.base = base }

    public func makeAsyncIterator() -> Iterator { Iterator(base: base.makeAsyncIterator()) }

    public struct Iterator: AsyncIteratorProtocol {
        public typealias Failure = MessagingError
        private var base: AsyncStream<Result<Element, MessagingError>>.Iterator
        private var finished = false

        fileprivate init(base: AsyncStream<Result<Element, MessagingError>>.Iterator) { self.base = base }

        public mutating func next() async throws(MessagingError) -> Element? {
            try await next(isolation: nil)
        }

        public mutating func next(isolation actor: isolated (any Actor)?) async throws(MessagingError) -> Element? {
            guard !finished else { return nil }
            switch await base.next(isolation: actor) {
            case nil:
                finished = true
                return nil
            case .success(let element)?:
                return element
            case .failure(let error)?:
                finished = true
                throw error
            }
        }
    }
}
