import AVFAudio
import Foundation

guard let bundle = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[1])) else {
    fatalError("Missing Obotok.app")
}

for name in ["WindowSeat.m4a", "File.wav", "Leaf.wav", "Pin.wav", "Done.wav"] {
    guard let url = bundle.url(forResource: name, withExtension: nil, subdirectory: "Sounds") else {
        fatalError("Missing \(name)")
    }
    let file = try AVAudioFile(forReading: url)
    let duration = Double(file.length) / file.processingFormat.sampleRate
    let expected = name.hasSuffix(".m4a") ? 79.99...80.01 : 0.1...0.7
    precondition(expected.contains(duration), "Unexpected duration of \(name)")
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else {
        fatalError("Invalid format of \(name)")
    }
    var peak: Float = 0
    var frames = 0
    while file.framePosition < file.length {
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else {
            fatalError("Cannot decode \(name)")
        }
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
            for sample in samples { peak = max(peak, abs(sample)) }
        }
        frames += Int(buffer.frameLength)
    }
    precondition(frames == file.length && peak > 0.01 && peak < 0.99, "Invalid signal in \(name)")
    print("Decoded \(name): \(duration) s, peak \(peak)")
}
