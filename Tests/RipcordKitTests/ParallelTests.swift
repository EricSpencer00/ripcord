import Testing
@testable import RipcordKit

@Suite("Parallel map")
struct ParallelTests {
    private final class Token: Sendable {}
    private struct WeakToken { weak var token: Token? }

    /// The results are whole tracks. When this leaked them, every render kept about 2 GB and the
    /// app reached 77 GB in one session.
    @Test("Results are released once the caller is done with them")
    func releasesResults() {
        var held = parallelMap(8) { _ in Token() }
        let watchers = held.map { WeakToken(token: $0) }
        #expect(watchers.allSatisfy { $0.token != nil })
        held = []
        #expect(watchers.allSatisfy { $0.token == nil }, "parallelMap kept its results alive")
    }

    @Test("Results come back in order")
    func keepsOrder() {
        #expect(parallelMap(64) { $0 * 2 } == (0..<64).map { $0 * 2 })
    }
}
