import Accelerate
import Foundation

/// Zero-phase, perfectly reconstructing band split.
///
/// The work is offline, so each low-pass runs forwards and then backwards over the whole signal.
/// That cancels its phase and squares its magnitude, which turns a 2nd-order Butterworth into the
/// Linkwitz-Riley 4th-order slope. Each band above is what is left after subtracting the bands
/// below it, and a Butterworth pair is power complementary, so that remainder has the matching
/// LR4 high-pass slope.
///
/// The bands sum back to the input exactly, sample for sample. A causal LR4 tree only sums to an
/// allpass, and that phase rotation alone raised true peak by 2 dB on real material before a single
/// band was compressed, leaving the limiter to undo peaks the crossover had made.
public enum Crossover {
    static let butterworthQ = 0.7071067811865476

    /// Isolates a single band from a channel.
    public static func isolate(band: Int, from samples: [Float],
                               crossovers: [Double], sampleRate: Double) -> [Float] {
        split(samples, crossovers: crossovers, sampleRate: sampleRate)[band]
    }

    /// Splits a channel into `crossovers.count + 1` bands, lowest first.
    public static func split(_ samples: [Float], crossovers: [Double], sampleRate: Double) -> [[Float]] {
        var rest = [Double](repeating: 0, count: samples.count)
        vDSP.convertElements(of: samples, to: &rest)
        var bands: [[Float]] = []
        for frequency in crossovers.sorted() {
            let low = zeroPhase(rest, .lowpass(freq: frequency, q: butterworthQ, sampleRate: sampleRate))
            rest = vDSP.subtract(rest, low)
            bands.append(single(low))
        }
        bands.append(single(rest))
        return bands
    }

    /// A biquad run forwards then backwards: zero phase, magnitude squared.
    static func zeroPhase(_ input: [Double], _ coefficients: BiquadCoefficients) -> [Double] {
        var forward = BiquadCascade([coefficients])
        var signal = input
        forward.process(&signal)
        signal.reverse()
        var backward = BiquadCascade([coefficients])
        backward.process(&signal)
        signal.reverse()
        return signal
    }

    private static func single(_ values: [Double]) -> [Float] {
        var out = [Float](repeating: 0, count: values.count)
        vDSP.convertElements(of: values, to: &out)
        return out
    }
}

/// Sums band buffers back into one signal.
public func sumBands(_ bands: [[Float]]) -> [Float] {
    guard let first = bands.first else { return [] }
    var out = first
    for band in bands.dropFirst() { out = vDSP.add(out, band) }
    return out
}
