import Foundation
import Testing
@testable import RipcordKit

@Suite("Peak growth")
struct PeakGrowthTests {
    @Test("The band split sums back to the input sample for sample")
    func splitReconstructsExactly() {
        let music = Signal.musicLike(seconds: 3)[0]
        let summed = sumBands(Crossover.split(music, crossovers: [120, 800, 5000], sampleRate: 48000))
        let worst = zip(summed, music).map { abs($0 - $1) }.max() ?? 0
        #expect(worst < 1e-5, "worst sample error \(worst)")
    }

    /// The causal crossover this replaced raised true peak by 2 dB on real material before any
    /// band was compressed. At 1:1 the dynamics stage has to be transparent.
    @Test("The dynamics stage at 1:1 does not raise true peak")
    func dynamicsAtUnityKeepsPeaks() {
        let music = Signal.musicLike(seconds: 6)
        let analysis = Analyzer.analyze(channels: music, sampleRate: 48000)
        var settings = ChainDesigner.design(for: analysis, intensity: .standard)
        settings.compressorBands = settings.compressorBands.map {
            var band = $0
            band.ratio = 1
            return band
        }
        let out = Masterer.dynamicsPass(music, sampleRate: 48000, settings: settings)
        let before = TruePeakMeter.working.truePeakDBTP(music)
        let after = TruePeakMeter.working.truePeakDBTP(out)
        #expect(abs(after - before) < 0.05, "true peak moved \(after - before) dB")
    }

    @Test("The soft clipper never passes its ceiling")
    func clipperBounded() {
        var samples = Signal.sine(frequency: 100, amplitude: 2.0, seconds: 0.5)
        let clipper = SoftClipper(ceilingDB: -3)
        let reduction = clipper.process(&samples)
        let peak = 20 * log10(Double(samples.map { abs($0) }.max() ?? 0))
        #expect(peak <= -3 + 1e-4)
        #expect(reduction > 8)
    }

    @Test("Without a delivery target the ceiling still holds on the certification meter",
          arguments: Intensity.allCases)
    func ceilingHoldsWithoutTarget(intensity: Intensity) {
        let music = Signal.gain(Signal.musicLike(seconds: 8), dB: 6)
        let result = Masterer().master(channels: music, sampleRate: 48000, intensity: intensity)
        let peak = TruePeakMeter.certification.truePeakDBTP(result.channels)
        #expect(peak <= result.settings.ceilingDBTP + 1e-3, "\(peak) dBTP over \(result.settings.ceilingDBTP)")
    }

    @Test("Intensity reaches the compressor, not only the loudness target")
    func intensityScalesCompression() {
        let analysis = Analyzer.analyze(channels: Signal.musicLike(seconds: 6), sampleRate: 48000)
        let ratios = Intensity.allCases.map {
            ChainDesigner.design(for: analysis, intensity: $0).compressorBands[0].ratio
        }
        #expect(ratios[0] < ratios[1] && ratios[1] < ratios[2], "\(ratios)")
    }

    @Test("A mix with an ordinary stereo image is not widened")
    func ordinaryImageKeepsWidth() {
        let left = Signal.pinkNoise(amplitude: 0.3, seconds: 4, seed: 1)
        let other = Signal.pinkNoise(amplitude: 0.3, seconds: 4, seed: 2)
        let right = zip(left, other).map { 0.85 * $0 + 0.6 * $1 }
        let analysis = Analyzer.analyze(channels: [left, right], sampleRate: 48000)
        #expect(analysis.correlation > 0.7 && analysis.correlation < 0.92, "\(analysis.correlation)")
        #expect(ChainDesigner.design(for: analysis, intensity: .standard).width == 1.0)
    }

    @Test("Decisions move smoothly with the measurement")
    func noStepAtThresholds() {
        let below = ChainDesigner.interpolate(11.99, [(6, 1.2), (12, 2.0), (16, 2.2)])
        let above = ChainDesigner.interpolate(12.01, [(6, 1.2), (12, 2.0), (16, 2.2)])
        #expect(abs(above - below) < 0.01)
    }
}
