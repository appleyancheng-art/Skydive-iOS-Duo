import AVFoundation

/// The phrase that asks the assistant to go on, as 48 kHz mono PCM. It is made on
/// this iPhone and goes only into the audio sent to OpenAI, never to a speaker.
@MainActor final class ContinueVoice {
    private let voice = AVSpeechSynthesizer()

    /// Nil if iOS produces nothing usable within a few seconds.
    func phrase(_ text: String, language: String?) async -> Data? {
        let utterance = AVSpeechUtterance(string:text)
        utterance.voice = language.flatMap(AVSpeechSynthesisVoice.init(language:))
        let (pieces,sink) = AsyncStream<[Int16]>.makeStream()
        let resampler = Resampler()
        // iOS calls back on a queue of its own.
        voice.write(utterance) { @Sendable buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { sink.finish(); return }
            sink.yield(resampler.convert(pcm))
        }
        let limit = Task { try await Task.sleep(for:.seconds(8)); sink.finish() }
        defer { limit.cancel(); voice.stopSpeaking(at:.immediate) }
        var samples = [Int16]()
        for await piece in pieces { samples += piece }
        // A fragment is worse than nothing. The native side takes at most six seconds.
        guard (12_000...288_000).contains(samples.count), samples.contains(where:{ abs(Int($0)) > 500 }) else { return nil }
        return samples.withUnsafeBufferPointer { Data(buffer:$0) }
    }

    /// Linear is enough for speech. Buffers arrive one after another.
    private final class Resampler: @unchecked Sendable {
        private var position = 0.0, last: Float = 0

        func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
            let count = Int(buffer.frameLength), stride = buffer.stride
            let input: [Float]
            if let data = buffer.floatChannelData { input = (0..<count).map { data[0][$0*stride] } }
            else if let data = buffer.int16ChannelData { input = (0..<count).map { Float(data[0][$0*stride])/32768 } }
            else { return [] }
            let step = buffer.format.sampleRate/48_000
            guard step > 0, count > 0 else { return [] }
            var output = [Int16]()
            // Position 0 is the last sample of the previous buffer.
            while position < Double(count) {
                let i = Int(position), part = Float(position-Double(i))
                let a = i == 0 ? last : input[i-1]
                output.append(Int16(max(-1,min(1,a+(input[i]-a)*part))*32767))
                position += step
            }
            position -= Double(count)
            last = input[count-1]
            return output
        }
    }
}
