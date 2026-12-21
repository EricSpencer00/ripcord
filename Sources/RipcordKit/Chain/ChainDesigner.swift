import Foundation

/// Turns a measurement into a plan. Pure: same analysis in, same settings out, no audio involved.
public enum ChainDesigner {
    /// Octave-band energy of a well-balanced master, in dB, aligned to `Analysis.bandEdges`.
    ///
    /// Stated as energy per octave, so pink noise would read as a flat line and this curve is the
    /// departure from pink that commercial masters actually show: a lift through the bass, a level
    /// midrange, and a steady rolloff above 2 kHz. Only the shape is used; the offset is arbitrary.
    public static let targetCurveDB: [Double] = [
        -4.0, 2.0, 3.0, 1.0, 0.0, -2.0, -3.5, -6.0, -10.0, -18.0,
    ]

    /// Bands whose measurement is least trustworthy get a tighter leash: the bottom octave is
    /// dominated by room noise and the top octave by lossy-codec rolloff.
    private static let bandLimitsDB: [Double] = [2.5, 4, 4, 4, 4, 4, 4, 4, 3, 2.5]

    public static func design(for analysis: Analysis, intensity: Intensity,
                              delivery: Delivery = .none) -> MasterSettings {
        let target = normalize(targetCurveDB)
        let measured = analysis.normalizedBands
        // How much the input already measures like a finished master, from 0 to 1. A sliding
        // score rather than a yes/no, so two nearly identical mixes either side of a cut-off do not
        // get two different masters.
        let mastered = masteredScore(analysis: analysis, target: target, measured: measured,
                                     intensity: intensity)
        let lightTouch = 1 - 0.5 * mastered

        let correction = intensity.correctionFactor * lightTouch
        var desired = [Double](repeating: 0, count: target.count)
        for i in desired.indices {
            desired[i] = ((target[i] - measured[i]) * correction)
                .clamped(to: -bandLimitsDB[i]...bandLimitsDB[i])
        }

        let toneBands = solveToneBands(desired: desired, sampleRate: analysis.sampleRate)
        let resonanceCuts = analysis.resonances.map { resonance in
            MasterSettings.EQBand(kind: .peak, frequency: resonance.frequency, q: 4.0,
                                  gainDB: -min(resonance.excessDB * 0.7, 3.0) * lightTouch)
        }

        return MasterSettings(
            intensity: intensity,
            delivery: delivery,
            highpassHz: highpassFrequency(for: analysis),
            desiredToneDB: desired,
            toneBands: toneBands,
            resonanceCuts: resonanceCuts,
            crossovers: [120, 800, 5000],
            compressorBands: compressorBands(for: analysis, mastered: mastered, intensity: intensity),
            width: width(for: analysis, mastered: mastered),
            monoBelowHz: analysis.lowCorrelation < 0.9 && analysis.channelCount > 1 ? 110 : 0,
            targetLUFS: intensity.targetLUFS,
            // A delivery target only ever tightens the ceiling. If the chosen intensity already
            // leaves more headroom than the target asks for, taking the target's number would be
            // pushing the master louder than the user asked in the name of a constraint.
            ceilingDBTP: min(intensity.ceilingDBTP, delivery.ceilingDBTP ?? .infinity),
            clipperAllowanceDB: intensity.clipperAllowanceDB,
            alreadyMastered: mastered >= 0.5)
    }

    // MARK: - Tone

    /// Chooses EQ gains so the *combined* response hits the desired per-band curve.
    ///
    /// Octave-spaced bells overlap heavily, so setting each band's gain to its desired value
    /// overshoots badly once they sum. A few rounds of measure-and-correct fixes that, and costs
    /// nothing because the response is evaluated analytically rather than by filtering audio.
    public static func solveToneBands(desired: [Double], sampleRate: Double) -> [MasterSettings.EQBand] {
        let centers = Analysis.bandEdges.map { sqrt($0.low * $0.high) }
        let nyquist = sampleRate / 2

        func makeBands(_ gains: [Double]) -> [MasterSettings.EQBand] {
            gains.indices.compactMap { i in
                guard abs(gains[i]) > 0.05 else { return nil }
                if i == 0 {
                    return .init(kind: .lowShelf, frequency: 70, q: 0.7, gainDB: gains[i])
                } else if i == gains.count - 1 {
                    return .init(kind: .highShelf, frequency: min(13000, nyquist * 0.6), q: 0.7, gainDB: gains[i])
                }
                return .init(kind: .peak, frequency: centers[i], q: 1.4, gainDB: gains[i])
            }
        }

        var gains = desired
        for _ in 0..<8 {
            let bands = makeBands(gains)
            let cascade = BiquadCascade(bands.map { $0.coefficients(sampleRate: sampleRate) })
            var maxError = 0.0
            for i in gains.indices {
                let probe = min(centers[i], nyquist * 0.95)
                let achieved = cascade.magnitudeDB(at: probe, sampleRate: sampleRate)
                let error = desired[i] - achieved
                maxError = max(maxError, abs(error))
                gains[i] = (gains[i] + error * 0.7).clamped(to: -(bandLimitsDB[i] + 3)...(bandLimitsDB[i] + 3))
            }
            if maxError < 0.05 { break }
        }
        return makeBands(gains)
    }

    static func highpassFrequency(for analysis: Analysis) -> Double {
        // A track with real sub content keeps more of it; one with only rumble down there loses it.
        let bands = analysis.normalizedBands
        let subRelativeToBass = bands[0] - bands[1]
        return interpolate(subRelativeToBass, [(-8, 34), (-4, 25)])
    }

    // MARK: - Dynamics

    static func compressorBands(for analysis: Analysis, mastered: Double,
                                intensity: Intensity) -> [MasterSettings.CompressorBand] {
        // Crest factor says how much dynamic range is left to work with. Squashing an
        // already-squashed track only makes it smaller, so the ratio backs off as crest falls. It
        // levels off above a normal mix's crest rather than climbing further, so the most dynamic
        // material is not the most compressed.
        let crest = analysis.crestFactorDB
        let designed = interpolate(crest, [(6, 1.2), (12, 2.0), (16, 2.2)])
        let threshold = interpolate(crest, [(6, -14), (12, -20), (16, -22)])
            + intensity.thresholdOffsetDB
        let pushed = 1 + (designed - 1) * intensity.compressionScale
        let ratio = pushed + (min(pushed, 1.3) - pushed) * mastered

        // Low bands need slow ballistics or the bass modulates; high bands need fast ones or
        // transients slip through.
        let timings: [(attack: Double, release: Double, thresholdOffset: Double)] = [
            (0.030, 0.250, 1.0),
            (0.020, 0.180, 0.0),
            (0.010, 0.120, 0.0),
            (0.005, 0.080, 2.0),
        ]
        return timings.map { timing in
            .init(thresholdDB: threshold + timing.thresholdOffset,
                  ratio: ratio,
                  attackSeconds: timing.attack,
                  releaseSeconds: timing.release)
        }
    }

    // MARK: - Stereo

    /// Pulls in material that is out of phase, and widens only material that is nearly mono. A
    /// mix with an ordinary stereo image is left as it was mixed.
    static func width(for analysis: Analysis, mastered: Double) -> Double {
        guard analysis.channelCount > 1 else { return 1.0 }
        let raw = interpolate(analysis.correlation, [(-0.2, 0.70), (0.2, 1.0), (0.92, 1.0), (1.0, 1.12)])
        return 1 + (raw - 1) * (1 - 0.5 * mastered)
    }

    // MARK: - Idempotence

    /// How far a file already measures like a finished master: 1 when it sits within half a LU of
    /// the target with every body band within 1 dB of the curve, falling to 0 by 2.5 LU or 3 dB.
    static func masteredScore(analysis: Analysis, target: [Double], measured: [Double],
                              intensity: Intensity) -> Double {
        guard analysis.integratedLUFS.isFinite else { return 0 }
        let loudnessError = abs(analysis.integratedLUFS - intensity.targetLUFS)
        let worstDeviation = (1...7).map { abs(target[$0] - measured[$0]) }.max() ?? 0
        return interpolate(loudnessError, [(0.5, 1), (2.5, 0)])
            * interpolate(worstDeviation, [(1, 1), (3, 0)])
    }

    /// Piecewise-linear lookup through `points`, held flat beyond either end.
    static func interpolate(_ x: Double, _ points: [(Double, Double)]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.0 { return first.1 }
        if x >= last.0 { return last.1 }
        for (a, b) in zip(points, points.dropFirst()) where x <= b.0 {
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        return last.1
    }

    static func normalize(_ curve: [Double]) -> [Double] {
        let referenceRange = 1...7
        let reference = referenceRange.map { curve[$0] }.reduce(0, +) / Double(referenceRange.count)
        return curve.map { $0 - reference }
    }
}

extension Comparable {
    public func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
