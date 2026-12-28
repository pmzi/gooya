import AVFoundation
import CoreAudio

/// Converts any PCM buffer to the 16 kHz mono float that TinyASR expects.
final class Resampler {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let converter: AVAudioConverter

    init?(from input: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: input, to: Self.format) else { return nil }
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let ratio = Self.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return [] }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}

/// Records one microphone while the user dictates.
final class Recorder {
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private let lock = NSLock()

    /// `onChunk` gets 16 kHz samples on the audio thread.
    /// `device` is a Core Audio device UID. Without one, or when it is unplugged, the system default is used.
    func start(device: String?, onChunk: @escaping ([Float]) -> Void, onLevel: @escaping (Float) -> Void) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let device, let id = Self.deviceID(uid: device) { try input.auAudioUnit.setDeviceID(id) }
        // The hardware format: the output format can still describe the previous device.
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, let resampler = Resampler(from: format) else {
            throw GooyaError("No microphone input available.")
        }
        lock.withLock { samples.removeAll() }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let chunk = resampler.convert(buffer)
            guard let self, !chunk.isEmpty else { return }
            self.lock.withLock { self.samples += chunk }
            onChunk(chunk)
            let rms = (chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
            DispatchQueue.main.async { onLevel(min(1, rms * 8)) }
        }
        try engine.start()
        self.engine = engine
    }

    private static func deviceID(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name = uid as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// Stops the engine, so the microphone indicator goes off between dictations.
    func stop() -> [Float] {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        return lock.withLock { samples }
    }
}
