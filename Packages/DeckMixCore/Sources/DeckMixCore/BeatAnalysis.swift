import Foundation

/// Offline tempo and beat-grid detection from mono samples.
///
/// The detector uses a zero-phase bass low-pass filter to separate kicks from
/// high-frequency percussion, finds the coarse tempo via autocorrelation, then
/// refines both tempo and beat phase across the full clip using floating-point
/// phase folding, trimmed weighted least-squares beat regression, and a 1 ms
/// beat-averaged kick-attack profile.
public enum BeatAnalysis {
    public struct Detection: Equatable {
        public let bpm: Double
        public let firstDownbeatFrame: Int
        public let confidence: Double

        public init(bpm: Double, firstDownbeatFrame: Int, confidence: Double) {
            self.bpm = bpm
            self.firstDownbeatFrame = firstDownbeatFrame
            self.confidence = confidence
        }
    }

    private struct SparseOnset {
        let index: Int
        let value: Float
    }

    private struct PhaseFoldResult {
        let peakScore: Double
        let meanScore: Double
        let phaseHops: Double
    }

    /// - Parameters:
    ///   - samples: Mono pulse-code values, nominally in -1...1.
    ///   - sampleRate: Frames per second of `samples`.
    ///   - bpmRange: Tempos the search is allowed to return.
    /// - Returns: Nil when the buffer is shorter than a few seconds or has no
    ///   repeating onset stronger than the background.
    public static func detect(
        samples: [Float],
        sampleRate: Double,
        bpmRange: ClosedRange<Double> = 70...175
    ) -> Detection? {
        guard sampleRate > 1, bpmRange.lowerBound > 0, bpmRange.upperBound > bpmRange.lowerBound else {
            return nil
        }
        let cappedCount = min(samples.count, Int(sampleRate * 120))
        guard Double(cappedCount) / sampleRate >= 3 else { return nil }

        let envelopeRate = 200.0
        let hop = max(1, Int((sampleRate / envelopeRate).rounded()))
        let bass = zeroPhaseLowpass(samples, count: cappedCount, sampleRate: sampleRate, cutoff: 130)
        let envelopes = buildEnvelopes(samples: samples, bass: bass, count: cappedCount, hop: hop)
        let onset = envelopes.combined
        let kickOnset = envelopes.kick
        guard onset.count > 8 else { return nil }

        let centered = centeredSignal(onset)
        let rate = sampleRate / Double(hop)
        let minLag = max(1, Int((rate * 60.0 / bpmRange.upperBound).rounded(.down)))
        let maxLag = min(centered.count / 2, Int((rate * 60.0 / bpmRange.lowerBound).rounded(.up)))
        guard minLag < maxLag else { return nil }

        var scores = [Float](repeating: 0, count: maxLag + 1)
        var bestLag = minLag
        var bestScore: Float = -.greatestFiniteMagnitude
        for lag in minLag...maxLag {
            let score = correlate(centered, lag: lag)
            scores[lag] = score
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }
        guard bestScore > 0 else { return nil }

        let zeroLag = centered.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(centered.count, 1))
        let normalized = zeroLag > 0 ? bestScore / zeroLag : 0
        let considered = (minLag...maxLag).map { scores[$0] }.sorted()
        let upper = considered[min(considered.count - 1, (considered.count * 9) / 10)]
        let contrast = (bestScore - max(upper, 0)) / bestScore
        // Noise has a flat autocorrelation, so its best lag is barely above the
        // 90th percentile and is a small fraction of the signal energy.
        guard normalized >= 0.12, contrast >= 0.35 else { return nil }
        let confidence = Double(min(1, max(0, contrast)))

        // Half-time lags often outscore the pulse, because every other kick
        // still lines up. Only consider moving faster than the raw winner, and
        // only when that faster lag is a real peak that the DJ-range weighting
        // prefers. Never slow a fast winner down: 174 should stay 174.
        let lag = fasterLagIfItWins(
            bestLag: bestLag,
            bestScore: bestScore,
            scores: scores,
            minLag: minLag,
            maxLag: maxLag,
            rate: rate,
            bpmRange: bpmRange
        )
        let coarsePeriod = parabolicLag(around: lag, scores: scores, minLag: minLag, maxLag: maxLag)

        // Refine the beat period across the whole clip using floating-point
        // phase folding so fractional hop periods never smear over long tracks.
        let combinedSparse = sparseOnsets(from: onset)
        let kickSparse = envelopes.hasBass ? sparseOnsets(from: kickOnset) : []
        let minPeriod = rate * 60.0 / bpmRange.upperBound
        let maxPeriod = rate * 60.0 / bpmRange.lowerBound
        var refinedPeriod = refinePeriod(
            initial: coarsePeriod,
            sparse: combinedSparse,
            totalHops: onset.count,
            minPeriod: minPeriod,
            maxPeriod: maxPeriod
        )

        // Prefer the bass/kick band when choosing beat phase so off-beat
        // hi-hats and mid/high percussion cannot steal the downbeat anchor.
        let combinedFold = phaseFold(period: refinedPeriod, sparse: combinedSparse)
        var useKickAnchor = false
        var consensusPhase = combinedFold.phaseHops
        if envelopes.hasBass, !kickSparse.isEmpty {
            let kickFold = phaseFold(period: refinedPeriod, sparse: kickSparse)
            if kickFold.meanScore > 0, kickFold.peakScore > kickFold.meanScore * 2.2 {
                useKickAnchor = true
                consensusPhase = kickFold.phaseHops
            }
        }
        let anchorOnset = useKickAnchor ? kickOnset : onset

        // Verify against the exact half-beat using raw low-pass energy so a
        // sharp off-beat transient does not beat the kick body.
        if envelopes.hasBass {
            consensusPhase = preferKickHalfBeat(
                phaseHops: consensusPhase,
                periodHops: refinedPeriod,
                anchorOnset: anchorOnset,
                bass: bass,
                count: cappedCount,
                hop: hop,
                sampleRate: sampleRate
            )
        }

        // Fit a trimmed weighted least-squares line to all matched beats across
        // the clip for sub-0.01 BPM precision and a consensus phase.
        if let fit = fitBeatLine(
            onset: anchorOnset,
            period: refinedPeriod,
            phase: consensusPhase,
            minPeriod: minPeriod,
            maxPeriod: maxPeriod
        ) {
            refinedPeriod = fit.period
            consensusPhase = fit.phase
        }

        let bpm = min(bpmRange.upperBound, max(bpmRange.lowerBound, rate * 60.0 / refinedPeriod))
        let exactBeatFrames = sampleRate * 60.0 / bpm
        let phaseFrames = consensusPhase * Double(hop)

        // Refine the consensus phase at 1 ms resolution using the beat-averaged
        // waveform energy profile so both decks lock to the kick attack.
        let refinedPhaseFrames = refineAnchorInSamples(
            phaseFrames: phaseFrames,
            beatFrames: exactBeatFrames,
            anchorOnset: anchorOnset,
            signal: useKickAnchor ? bass : samples,
            count: cappedCount,
            hop: hop,
            sampleRate: sampleRate
        )

        let downbeat = firstActiveDownbeatFrame(
            phaseFrames: refinedPhaseFrames,
            beatFrames: exactBeatFrames,
            anchorOnset: anchorOnset,
            fallbackOnset: onset,
            hop: hop,
            sampleCount: cappedCount
        )
        return Detection(bpm: bpm, firstDownbeatFrame: downbeat, confidence: min(1, max(0, confidence)))
    }

    /// Forward-backward 1-pole lowpass (12 dB/octave, zero group delay).
    private static func zeroPhaseLowpass(
        _ samples: [Float],
        count: Int,
        sampleRate: Double,
        cutoff: Double
    ) -> [Float] {
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        let dt = 1.0 / sampleRate
        let rc = 1.0 / (2.0 * Double.pi * cutoff)
        let alpha = Float(dt / (rc + dt))
        var state: Float = 0
        for index in 0..<count {
            state += alpha * (samples[index] - state)
            output[index] = state
        }
        state = output[count - 1]
        for index in stride(from: count - 1, through: 0, by: -1) {
            state += alpha * (output[index] - state)
            output[index] = state
        }
        return output
    }

    private static func buildEnvelopes(
        samples: [Float],
        bass: [Float],
        count: Int,
        hop: Int
    ) -> (combined: [Float], kick: [Float], hasBass: Bool) {
        let frames = count / hop
        guard frames > 1 else { return ([], [], false) }
        var fullEnergy = [Float](repeating: 0, count: frames)
        var bassEnergy = [Float](repeating: 0, count: frames)
        let inverse = 1 / Float(hop)
        for frame in 0..<frames {
            let start = frame * hop
            var full: Float = 0
            var low: Float = 0
            for offset in 0..<hop {
                let sample = samples[start + offset]
                let bassSample = bass[start + offset]
                full += sample * sample
                low += bassSample * bassSample
            }
            fullEnergy[frame] = sqrt(full * inverse)
            bassEnergy[frame] = sqrt(low * inverse)
        }

        var combined = [Float](repeating: 0, count: frames)
        var kick = [Float](repeating: 0, count: frames)
        var combinedPeak: Float = 0
        var kickPeak: Float = 0
        var fullDiffPeak: Float = 0
        var prevFull: Float = 0
        var prevBass: Float = 0
        for index in 0..<frames {
            let fullDelta = max(0, fullEnergy[index] - prevFull)
            let bassDelta = max(0, bassEnergy[index] - prevBass)
            prevFull = fullEnergy[index]
            prevBass = bassEnergy[index]
            if fullDelta > fullDiffPeak { fullDiffPeak = fullDelta }
            kick[index] = bassDelta
            if bassDelta > kickPeak { kickPeak = bassDelta }
            let blended = 0.35 * fullDelta + 0.65 * bassDelta
            combined[index] = blended
            if blended > combinedPeak { combinedPeak = blended }
        }
        if combinedPeak > 0 {
            for index in combined.indices { combined[index] /= combinedPeak }
        }
        if kickPeak > 0 {
            for index in kick.indices { kick[index] /= kickPeak }
        }
        let hasBass = kickPeak > fullDiffPeak * 0.12 && kickPeak > 1e-5
        return (combined, kick, hasBass)
    }

    private static func sparseOnsets(from onset: [Float]) -> [SparseOnset] {
        var sparse: [SparseOnset] = []
        sparse.reserveCapacity(onset.count / 4)
        for index in onset.indices where onset[index] > 0.04 {
            sparse.append(SparseOnset(index: index, value: onset[index]))
        }
        if sparse.count >= 8 { return sparse }
        sparse.removeAll(keepingCapacity: true)
        for index in onset.indices where onset[index] > 0 {
            sparse.append(SparseOnset(index: index, value: onset[index]))
        }
        return sparse
    }

    private static func phaseFold(period: Double, sparse: [SparseOnset]) -> PhaseFoldResult {
        guard period > 1, !sparse.isEmpty else {
            return PhaseFoldResult(peakScore: 0, meanScore: 0, phaseHops: 0)
        }
        let bins = max(48, min(512, Int((period * 2).rounded())))
        var histogram = [Float](repeating: 0, count: bins)
        let invPeriod = 1.0 / period
        let binsDouble = Double(bins)
        for item in sparse {
            let cycles = Double(item.index) * invPeriod
            let frac = cycles - floor(cycles)
            let pos = frac * binsDouble
            let base = Int(pos)
            let b0 = base % bins
            let b1 = (b0 + 1) % bins
            let w1 = Float(pos - Double(base))
            histogram[b0] += item.value * (1 - w1)
            histogram[b1] += item.value * w1
        }

        // Narrow circular smooth (~±2.5 ms) to handle slight timing jitter.
        var smoothed = [Float](repeating: 0, count: bins)
        var bestBin = 0
        var bestVal: Float = -1
        var sum: Float = 0
        for bin in 0..<bins {
            let prev = histogram[(bin + bins - 1) % bins]
            let curr = histogram[bin]
            let next = histogram[(bin + 1) % bins]
            let value = 0.25 * prev + 0.5 * curr + 0.25 * next
            smoothed[bin] = value
            sum += value
            if value > bestVal {
                bestVal = value
                bestBin = bin
            }
        }
        let left = Double(smoothed[(bestBin + bins - 1) % bins])
        let mid = Double(smoothed[bestBin])
        let right = Double(smoothed[(bestBin + 1) % bins])
        let denom = left - 2 * mid + right
        var delta = 0.0
        if abs(denom) > 1e-9 {
            delta = min(0.5, max(-0.5, 0.5 * (left - right) / denom))
        }
        var refinedBin = Double(bestBin) + delta
        if refinedBin < 0 { refinedBin += binsDouble }
        if refinedBin >= binsDouble { refinedBin -= binsDouble }
        let phaseHops = refinedBin / binsDouble * period
        return PhaseFoldResult(
            peakScore: Double(bestVal),
            meanScore: Double(sum) / binsDouble,
            phaseHops: phaseHops
        )
    }

    private static func refinePeriod(
        initial: Double,
        sparse: [SparseOnset],
        totalHops: Int,
        minPeriod: Double,
        maxPeriod: Double
    ) -> Double {
        guard initial > 1, !sparse.isEmpty, totalHops > Int(initial * 3) else { return initial }
        let low = max(minPeriod, initial * 0.96)
        let high = min(maxPeriod, initial * 1.04)
        guard high > low else { return min(maxPeriod, max(minPeriod, initial)) }

        // Main lobe width of phase folding over N hops is ~P^2 / N.
        // Step at <= 1/4 lobe width so the true peak is never skipped.
        let lobeStep = (initial * initial) / (4.0 * Double(max(totalHops, 1)))
        let coarseStep = min(0.25, max(0.015, lobeStep))

        var bestPeriod = min(high, max(low, initial))
        var bestScore = phaseFold(period: bestPeriod, sparse: sparse).peakScore
        var candidate = low
        while candidate <= high + 1e-9 {
            let p = min(high, candidate)
            let score = phaseFold(period: p, sparse: sparse).peakScore
            if score > bestScore {
                bestScore = score
                bestPeriod = p
            }
            candidate += coarseStep
        }

        // Two zoom stages down to ~0.001 hop precision (~0.0013 BPM at 128 BPM).
        var radius = coarseStep * 2.0
        for _ in 0..<2 {
            let spanLow = max(low, bestPeriod - radius)
            let spanHigh = min(high, bestPeriod + radius)
            let steps = 24
            let step = (spanHigh - spanLow) / Double(steps)
            guard step > 1e-6 else { break }
            for i in 0...steps {
                let p = spanLow + Double(i) * step
                let score = phaseFold(period: p, sparse: sparse).peakScore
                if score > bestScore {
                    bestScore = score
                    bestPeriod = p
                }
            }
            radius = step * 2.0
        }
        return bestPeriod
    }

    /// Compare candidate phase against its exact half-beat using raw low-pass
    /// energy in the 30 ms following each beat, preventing off-beat percussion
    /// from taking the downbeat when kicks are present.
    private static func preferKickHalfBeat(
        phaseHops: Double,
        periodHops: Double,
        anchorOnset: [Float],
        bass: [Float],
        count: Int,
        hop: Int,
        sampleRate: Double
    ) -> Double {
        let halfPhase = positiveModulo(phaseHops + periodHops * 0.5, periodHops)
        let mainEnergy = averagePostBeatEnergy(
            phaseHops: phaseHops,
            periodHops: periodHops,
            signal: bass,
            count: count,
            hop: hop,
            sampleRate: sampleRate
        )
        let halfEnergy = averagePostBeatEnergy(
            phaseHops: halfPhase,
            periodHops: periodHops,
            signal: bass,
            count: count,
            hop: hop,
            sampleRate: sampleRate
        )
        guard halfEnergy > mainEnergy * 1.35 else { return phaseHops }

        let mainOnset = averageOnsetAtPhase(phaseHops: phaseHops, periodHops: periodHops, onset: anchorOnset)
        let halfOnset = averageOnsetAtPhase(phaseHops: halfPhase, periodHops: periodHops, onset: anchorOnset)
        if halfOnset >= mainOnset * 0.55 {
            return halfPhase
        }
        return phaseHops
    }

    private static func averagePostBeatEnergy(
        phaseHops: Double,
        periodHops: Double,
        signal: [Float],
        count: Int,
        hop: Int,
        sampleRate: Double
    ) -> Double {
        let window = max(1, Int((0.030 * sampleRate).rounded()))
        let periodFrames = periodHops * Double(hop)
        guard periodFrames > 1 else { return 0 }
        var total = 0.0
        var beats = 0
        var beatIndex = 0
        while true {
            let start = Int((phaseHops * Double(hop) + Double(beatIndex) * periodFrames).rounded())
            if start + window > count { break }
            if start >= 0 {
                var sumSq: Double = 0
                for offset in 0..<window {
                    let s = Double(signal[start + offset])
                    sumSq += s * s
                }
                total += sqrt(sumSq / Double(window))
                beats += 1
            }
            beatIndex += 1
        }
        return beats > 0 ? total / Double(beats) : 0
    }

    private static func averageOnsetAtPhase(phaseHops: Double, periodHops: Double, onset: [Float]) -> Double {
        guard periodHops > 1, !onset.isEmpty else { return 0 }
        var total = 0.0
        var count = 0
        var beatIndex = 0
        while true {
            let center = Int((phaseHops + Double(beatIndex) * periodHops).rounded())
            if center >= onset.count { break }
            let lo = max(0, center - 1)
            let hi = min(onset.count - 1, center + 1)
            var peak: Float = 0
            for idx in lo...hi where onset[idx] > peak { peak = onset[idx] }
            total += Double(peak)
            count += 1
            beatIndex += 1
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// Trimmed weighted linear regression of beat peak positions across the clip.
    private static func fitBeatLine(
        onset: [Float],
        period: Double,
        phase: Double,
        minPeriod: Double,
        maxPeriod: Double
    ) -> (period: Double, phase: Double)? {
        guard period > 1, !onset.isEmpty else { return nil }
        let searchRadius = max(2, min(6, Int((period * 0.10).rounded())))
        var points: [(m: Double, t: Double, w: Double)] = []
        var beatIndex = 0
        while true {
            let expected = phase + Double(beatIndex) * period
            if expected >= Double(onset.count) { break }
            let center = Int(expected.rounded())
            let lo = max(0, center - searchRadius)
            let hi = min(onset.count - 1, center + searchRadius)
            var peakIdx = lo
            for idx in lo...hi where onset[idx] > onset[peakIdx] {
                peakIdx = idx
            }
            if onset[peakIdx] >= 0.18 {
                let subHop = parabolicPeak(onset, at: peakIdx)
                points.append((m: Double(beatIndex), t: subHop, w: Double(onset[peakIdx])))
            }
            beatIndex += 1
        }

        guard points.count >= 6,
              let firstM = points.first?.m,
              let lastM = points.last?.m,
              lastM - firstM >= 6 else {
            return nil
        }

        guard var fit = weightedLinearRegression(points) else { return nil }
        let outlierLimit = max(1.5, period * 0.05)
        let inliers = points.filter { abs($0.t - (fit.intercept + fit.slope * $0.m)) <= outlierLimit }
        if inliers.count >= 6,
           let inFirst = inliers.first?.m,
           let inLast = inliers.last?.m,
           inLast - inFirst >= 6,
           let refit = weightedLinearRegression(inliers) {
            fit = refit
        }

        guard fit.slope >= minPeriod,
              fit.slope <= maxPeriod,
              abs(fit.slope - period) / period <= 0.015 else {
            return nil
        }
        return (period: fit.slope, phase: positiveModulo(fit.intercept, fit.slope))
    }

    private static func weightedLinearRegression(
        _ points: [(m: Double, t: Double, w: Double)]
    ) -> (intercept: Double, slope: Double)? {
        var sumW = 0.0
        var sumM = 0.0
        var sumT = 0.0
        for p in points {
            sumW += p.w
            sumM += p.w * p.m
            sumT += p.w * p.t
        }
        guard sumW > 0 else { return nil }
        let meanM = sumM / sumW
        let meanT = sumT / sumW
        var num = 0.0
        var den = 0.0
        for p in points {
            let dm = p.m - meanM
            num += p.w * dm * (p.t - meanT)
            den += p.w * dm * dm
        }
        guard den > 1e-6 else { return nil }
        let slope = num / den
        let intercept = meanT - slope * meanM
        guard slope.isFinite, intercept.isFinite else { return nil }
        return (intercept: intercept, slope: slope)
    }

    /// Build a 1 ms beat-averaged causal energy profile (6 ms RMS window,
    /// stepped every 1 ms) across active beats so low-frequency carrier zero
    /// crossings cannot split a kick, and lock onto the first rising edge.
    private static func refineAnchorInSamples(
        phaseFrames: Double,
        beatFrames: Double,
        anchorOnset: [Float],
        signal: [Float],
        count: Int,
        hop: Int,
        sampleRate: Double
    ) -> Double {
        let subHop = max(1, Int((sampleRate / 1000.0).rounded()))
        let windowSamples = max(subHop, Int((sampleRate * 0.006).rounded()))
        let halfBins = 24
        let binCount = halfBins * 2 + 1
        var profile = [Double](repeating: 0, count: binCount)
        var activeBeats = 0
        let searchRadius = max(2, min(6, Int((beatFrames / Double(hop) * 0.10).rounded())))

        var beatIndex = 0
        while true {
            let centerFrame = Int((phaseFrames + Double(beatIndex) * beatFrames).rounded())
            if centerFrame + (halfBins + 1) * subHop > count { break }
            if centerFrame - halfBins * subHop - windowSamples >= 0 {
                let hopCenter = centerFrame / hop
                let lo = max(0, hopCenter - searchRadius)
                let hi = min(anchorOnset.count - 1, hopCenter + searchRadius)
                var localPeak: Float = 0
                if lo <= hi {
                    for idx in lo...hi where anchorOnset[idx] > localPeak { localPeak = anchorOnset[idx] }
                }
                if localPeak >= 0.25 {
                    for bin in 0..<binCount {
                        let end = centerFrame + (bin - halfBins) * subHop
                        let start = end - windowSamples
                        var sumSq = 0.0
                        for idx in start..<end {
                            let s = Double(signal[idx])
                            sumSq += s * s
                        }
                        profile[bin] += sqrt(sumSq / Double(windowSamples))
                    }
                    activeBeats += 1
                }
            }
            beatIndex += 1
        }
        guard activeBeats >= 3 else { return positiveModulo(phaseFrames, beatFrames) }
        for bin in 0..<binCount { profile[bin] /= Double(activeBeats) }

        let peakLow = max(0, halfBins - 8)
        let peakHigh = min(binCount - 1, halfBins + 18)
        var peakBin = halfBins
        for bin in peakLow...peakHigh where profile[bin] > profile[peakBin] {
            peakBin = bin
        }
        let peakVal = profile[peakBin]
        guard peakVal > 1e-6 else { return positiveModulo(phaseFrames, beatFrames) }

        let floorEnd = max(0, halfBins - 6)
        var floorSamples = Array(profile[0...floorEnd])
        floorSamples.sort()
        let floorVal = floorSamples[min(floorSamples.count - 1, floorSamples.count / 3)]
        let rise = peakVal - floorVal
        guard rise > peakVal * 0.15 else { return positiveModulo(phaseFrames, beatFrames) }

        let threshold = floorVal + 0.25 * rise
        let scanStart = max(1, halfBins - 14)
        var attackBin = Double(halfBins)
        if scanStart <= peakBin {
            for bin in scanStart...peakBin {
                if profile[bin] >= threshold && profile[bin - 1] < threshold {
                    let lowVal = profile[bin - 1]
                    let highVal = profile[bin]
                    let span = highVal - lowVal
                    let frac = span > 1e-9 ? (threshold - lowVal) / span : 0
                    attackBin = Double(bin - 1) + min(1, max(0, frac))
                    break
                }
            }
        }

        let offsetBins = min(12.0, max(-12.0, attackBin - Double(halfBins)))
        let offsetFrames = offsetBins * Double(subHop)
        return positiveModulo(phaseFrames + offsetFrames, beatFrames)
    }

    /// Pick the first on-grid beat that has an actual onset, so leading clicks
    /// are ignored and tracks with a silent intro anchor at their first beat.
    private static func firstActiveDownbeatFrame(
        phaseFrames: Double,
        beatFrames: Double,
        anchorOnset: [Float],
        fallbackOnset: [Float],
        hop: Int,
        sampleCount: Int
    ) -> Int {
        guard beatFrames > 1, sampleCount > 0 else { return 0 }
        let periodHops = beatFrames / Double(hop)
        let tolerance = max(2, min(8, Int((periodHops * 0.12).rounded())))

        func earliestHit(in onset: [Float], threshold: Float) -> Int? {
            // If phaseFrames wrapped just shy of a full beat (i.e. within ~8%
            // of beat 0 at frame 0), check beat -1 clamped to frame 0 first.
            let startIndex = phaseFrames > beatFrames * 0.92 ? -1 : 0
            var beatIndex = startIndex
            while true {
                let raw = phaseFrames + Double(beatIndex) * beatFrames
                if raw >= Double(sampleCount) { break }
                let frame = max(0, Int(raw.rounded()))
                let hopCenter = frame / hop
                let lo = max(0, hopCenter - tolerance)
                let hi = min(onset.count - 1, hopCenter + tolerance)
                if lo <= hi {
                    var peak: Float = 0
                    for idx in lo...hi where onset[idx] > peak { peak = onset[idx] }
                    if peak >= threshold {
                        return min(sampleCount - 1, frame)
                    }
                }
                beatIndex += 1
            }
            return nil
        }

        if let hit = earliestHit(in: anchorOnset, threshold: 0.30) { return hit }
        if let hit = earliestHit(in: fallbackOnset, threshold: 0.30) { return hit }
        if let hit = earliestHit(in: fallbackOnset, threshold: 0.15) { return hit }
        let start = phaseFrames > beatFrames * 0.92 ? 0 : Int(phaseFrames.rounded())
        return min(sampleCount - 1, max(0, start))
    }

    private static func centeredSignal(_ onset: [Float]) -> [Float] {
        let mean = onset.reduce(0, +) / Float(onset.count)
        return onset.map { $0 - mean }
    }

    private static func correlate(_ values: [Float], lag: Int) -> Float {
        guard lag > 0, lag < values.count else { return 0 }
        let count = values.count - lag
        var sum: Float = 0
        for index in 0..<count {
            sum += values[index] * values[index + lag]
        }
        return sum / Float(count)
    }

    private static func fasterLagIfItWins(
        bestLag: Int,
        bestScore: Float,
        scores: [Float],
        minLag: Int,
        maxLag: Int,
        rate: Double,
        bpmRange: ClosedRange<Double>
    ) -> Int {
        var lag = bestLag
        for _ in 0..<2 {
            let bpm = rate * 60.0 / Double(lag)
            let doubled = bpm * 2
            guard doubled <= bpmRange.upperBound + 0.01 else { break }
            let target = max(minLag, min(maxLag, Int((rate * 60.0 / doubled).rounded())))
            let lo = max(minLag, target - 1)
            let hi = min(maxLag, target + 1)
            var faster = target
            for candidate in lo...hi where scores[candidate] > scores[faster] {
                faster = candidate
            }
            guard faster < lag, faster > 0 else { break }
            let fasterScore = scores[faster]
            guard fasterScore >= bestScore * 0.5 else { break }
            let fasterBPM = rate * 60.0 / Double(faster)
            let fasterWeighted = fasterScore * tempoWeight(fasterBPM)
            let currentWeighted = scores[lag] * tempoWeight(bpm)
            if fasterWeighted >= currentWeighted {
                lag = faster
            } else {
                break
            }
        }
        return lag
    }

    /// Peaks near 124 BPM and falls off toward the edges of the search range.
    private static func tempoWeight(_ bpm: Double) -> Float {
        let distance = (bpm - 124.0) / 36.0
        return Float(exp(-0.5 * distance * distance))
    }

    private static func parabolicPeak(_ values: [Float], at index: Int) -> Double {
        guard index > 0, index < values.count - 1 else { return Double(index) }
        let left = Double(values[index - 1])
        let mid = Double(values[index])
        let right = Double(values[index + 1])
        let denominator = left - 2 * mid + right
        guard abs(denominator) > 1e-9 else { return Double(index) }
        let delta = min(0.5, max(-0.5, 0.5 * (left - right) / denominator))
        return Double(index) + delta
    }

    private static func parabolicLag(around lag: Int, scores: [Float], minLag: Int, maxLag: Int) -> Double {
        guard lag > minLag, lag < maxLag else { return Double(lag) }
        let left = scores[lag - 1]
        let mid = scores[lag]
        let right = scores[lag + 1]
        let denominator = left - 2 * mid + right
        guard abs(denominator) > 1e-8 else { return Double(lag) }
        var delta = 0.5 * Double(left - right) / Double(denominator)
        delta = min(0.5, max(-0.5, delta))
        return Double(lag) + delta
    }

    private static func positiveModulo(_ value: Double, _ period: Double) -> Double {
        guard period > 0 else { return 0 }
        let remainder = value.truncatingRemainder(dividingBy: period)
        return remainder >= 0 ? remainder : remainder + period
    }
}
