import Foundation

/// Memoryless soft clipper: linear up to a knee, then a tanh curve that never passes `ceiling`.
///
/// It sits in front of the limiter and takes the tallest, shortest transients, which are the ones
/// a limiter can only remove by pulling the whole signal down around them.
public struct SoftClipper: Sendable {
    public var ceiling: Float
    /// Where the curve leaves the straight line, in dB below the ceiling.
    public var kneeDB: Double

    public init(ceilingDB: Double, kneeDB: Double = 2) {
        ceiling = Float(pow(10, ceilingDB / 20))
        self.kneeDB = kneeDB
    }

    /// Clips in place and returns how far the highest sample was brought down, in dB (>= 0).
    @discardableResult
    public func process(_ samples: inout [Float]) -> Double {
        let knee = ceiling * Float(pow(10, -kneeDB / 20))
        let span = ceiling - knee
        var worst: Float = 0
        for i in samples.indices {
            let x = samples[i]
            let magnitude = abs(x)
            guard magnitude > knee else { continue }
            worst = max(worst, magnitude)
            let shaped = knee + span * tanh((magnitude - knee) / span)
            samples[i] = x < 0 ? -shaped : shaped
        }
        guard worst > knee else { return 0 }
        let shaped = knee + span * tanh((worst - knee) / span)
        return 20 * log10(Double(worst / shaped))
    }
}
