import Accelerate

enum Chunker {
    /// Splits audio at the quietest moment in each search window so words are not cut in half.
    static func split(_ samples: [Float], minSeconds: Double = 15, maxSeconds: Double = 25,
                      sampleRate: Int = AudioLoader.sampleRate) -> [Range<Int>] {
        let minLength = Int(minSeconds * Double(sampleRate)), maxLength = Int(maxSeconds * Double(sampleRate))
        var ranges: [Range<Int>] = [], start = 0
        while samples.count - start > maxLength {
            let cut = quietest(in: start + minLength..<start + maxLength, of: samples, sampleRate: sampleRate)
            ranges.append(start..<cut)
            start = cut
        }
        if start < samples.count { ranges.append(start..<samples.count) }
        return ranges
    }

    /// The quietest moment around a position, by default within 10 s either side.
    static func quietPoint(in samples: [Float], near position: Int, within reach: Int = 10 * AudioLoader.sampleRate,
                           sampleRate: Int = AudioLoader.sampleRate) -> Int {
        let window = position - reach..<position + reach
        return quietest(in: window.clamped(to: 0..<samples.count), of: samples, sampleRate: sampleRate)
    }

    private static func quietest(in range: Range<Int>, of samples: [Float], sampleRate: Int) -> Int {
        let frame = sampleRate / 50  // 20 ms
        return samples.withUnsafeBufferPointer { buffer in
            let energies = stride(from: range.lowerBound, to: range.upperBound - frame, by: frame).map {
                vDSP.sumOfSquares(UnsafeBufferPointer(rebasing: buffer[$0..<$0 + frame]))
            }
            // Smoothed over 5 frames, so a pause beats a brief dip inside a word.
            let smoothed = vDSP.slidingWindowSum(energies, usingWindowLength: 5)
            return range.lowerBound + (Int(vDSP.indexOfMinimum(smoothed).0) + 2) * frame + frame / 2
        }
    }
}
