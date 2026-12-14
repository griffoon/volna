#if os(macOS)
import AudioToolbox

/// The Windows Freeverb hall, with delay lines prepared before the audio callback.
struct PlaybackReverb {
    private struct Delay {
        var samples: [Float]
        var index = 0
        var filtered: Float = 0

        init(length: Int) {
            samples = Array(repeating: 0, count: max(1, length))
        }

        mutating func comb(_ input: Float) -> Float {
            let delayed = samples[index]
            filtered = delayed * 0.7 + filtered * 0.3
            write(input + filtered * 0.88)
            return delayed
        }

        mutating func allpass(_ input: Float) -> Float {
            let delayed = samples[index]
            write(input + delayed * 0.5)
            return delayed - input
        }

        private mutating func write(_ sample: Float) {
            samples[index] = sample
            index += 1
            if index == samples.count { index = 0 }
        }

        mutating func reset() {
            samples.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            index = 0
            filtered = 0
        }
    }

    private struct Channel {
        var combs: [Delay]
        var allpasses: [Delay]

        init(rate: Double, spread: Int) {
            func delay(_ length: Int) -> Delay {
                Delay(length: Int(Double(length + spread) * rate / 44_100))
            }
            combs = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617].map(delay)
            allpasses = [556, 441, 341, 225].map(delay)
        }

        mutating func process(_ input: Float) -> Float {
            var output: Float = 0
            for i in combs.indices { output += combs[i].comb(input) }
            for i in allpasses.indices { output = allpasses[i].allpass(output) }
            return output
        }

        mutating func reset() {
            for i in combs.indices { combs[i].reset() }
            for i in allpasses.indices { allpasses[i].reset() }
        }
    }

    private var channels: [Channel]
    private var nextTime: Double?

    init(rate: Double, channelCount: Int) {
        channels = (0..<channelCount).map { Channel(rate: rate, spread: $0.isMultiple(of: 2) ? 0 : 23) }
    }

    mutating func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int,
                          amount: Float, startTime: Double?, rate: Double) {
        guard !buffers.isEmpty, buffers.count == channels.count else { return }
        if let expected = nextTime,
           amount <= 0.001 || startTime.map({ abs($0 - expected) > 0.08 }) == true {
            for i in channels.indices { channels[i].reset() }
        }
        guard amount > 0.001 else {
            nextTime = nil
            return
        }
        nextTime = startTime.map { $0 + Double(frames) / rate }
        let wet = amount * 2.4
        let dry = 1 - amount * 0.4
        let inputGain = Float(0.015) / Float(channels.count)
        for frame in 0..<frames {
            var input: Float = 0
            for buffer in buffers {
                input += buffer.mData?.assumingMemoryBound(to: Float.self)[frame] ?? 0
            }
            for i in buffers.indices {
                guard let data = buffers[i].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let output = data[frame] * dry + channels[i].process(input * inputGain) * wet
                data[frame] = min(1, max(-1, output))
            }
        }
    }
}
#endif
