import Foundation

/// Runs `count` independent jobs across the cores and returns their results in order.
///
/// The chain is full of work that is independent per channel or per band and serial inside each
/// one (an IIR filter cannot be split along time), so spreading the jobs is where the wall-clock
/// time goes.
func parallelMap<T>(_ count: Int, _ body: (Int) -> T) -> [T] {
    guard count > 1 else { return (0..<count).map(body) }
    let results = UnsafeMutableBufferPointer<T?>.allocate(capacity: count)
    results.initialize(repeating: nil)
    // Deallocating alone frees the slots but not the buffers they own, which here are whole tracks.
    defer {
        results.deinitialize()
        results.deallocate()
    }
    nonisolated(unsafe) let slots = results
    withoutActuallyEscaping(body) { body in
        nonisolated(unsafe) let job = body
        DispatchQueue.concurrentPerform(iterations: count) { index in
            slots[index] = job(index)
        }
    }
    return results.map { $0! }
}
