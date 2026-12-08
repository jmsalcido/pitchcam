import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Runs one SCStream for the whole session and writes HEVC .mov segments via
/// SCRecordingOutput. Pause = end the current segment; resume = start a new one.
@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCStreamOutput, SCRecordingOutputDelegate {
    struct Config {
        let width: Int
        let height: Int
        let sourceRect: CGRect?
        let fps: Int
        let micID: String?
        let systemAudio: Bool
    }

    let workDir: URL
    var onError: ((Error) -> Void)?
    private(set) var segments: [URL] = []

    private let config: Config
    private var stream: SCStream?
    private var current: SCRecordingOutput?
    private var counter = 0
    private var waiters: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    private let sampleQueue = DispatchQueue(label: "pitchcam.samples", qos: .userInteractive)

    nonisolated(unsafe) private var peak: Float = 0
    nonisolated private let peakLock = NSLock()

    init(config: Config, workDir: URL) {
        self.config = config
        self.workDir = workDir
    }

    /// Mic peak (0…1) since the last call.
    func takePeak() -> Float {
        peakLock.lock()
        defer { peak = 0; peakLock.unlock() }
        return peak
    }

    func start(filter: SCContentFilter) async throws {
        let c = SCStreamConfiguration()
        c.width = config.width
        c.height = config.height
        if let r = config.sourceRect { c.sourceRect = r }
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        c.queueDepth = 8
        c.showsCursor = true
        c.captureResolution = .best
        c.capturesAudio = config.systemAudio
        c.excludesCurrentProcessAudio = true
        if let mic = config.micID {
            c.captureMicrophone = true
            c.microphoneCaptureDeviceID = mic
        }

        let s = SCStream(filter: filter, configuration: c, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if config.micID != nil { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue) }
        if config.systemAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue) }
        stream = s
        try beginSegment()
        try await s.startCapture()
    }

    func beginSegment() throws {
        guard let s = stream, current == nil else { return }
        counter += 1
        let url = workDir.appendingPathComponent(String(format: "segment-%03d.mov", counter))
        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = url
        rc.outputFileType = .mov
        rc.videoCodecType = .hevc
        let out = SCRecordingOutput(configuration: rc, delegate: self)
        try s.addRecordingOutput(out)
        current = out
        segments.append(url)
    }

    func endSegment() async {
        guard let s = stream, let out = current else { return }
        current = nil
        let id = ObjectIdentifier(out)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters[id] = c
            do { try s.removeRecordingOutput(out) } catch { resume(id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.resume(id) }
        }
    }

    func discardSegments() {
        segments.forEach { try? FileManager.default.removeItem(at: $0) }
        segments = []
    }

    func finish() async {
        await endSegment()
        try? await stream?.stopCapture()
        stream = nil
    }

    /// Segments that actually contain data.
    func usableSegments() -> [URL] {
        segments.filter {
            let size = (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int) ?? 0
            return size > 4096
        }
    }

    private func resume(_ id: ObjectIdentifier) {
        waiters.removeValue(forKey: id)?.resume()
    }

    // MARK: delegates (called off the main thread)

    nonisolated func recordingOutputDidFinishRecording(_ out: SCRecordingOutput) {
        let id = ObjectIdentifier(out)
        Task { @MainActor in self.resume(id) }
    }

    nonisolated func recordingOutput(_ out: SCRecordingOutput, didFailWithError error: Error) {
        let id = ObjectIdentifier(out)
        Task { @MainActor in
            self.resume(id)
            self.onError?(error)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in self.onError?(error) }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .microphone, sb.isValid,
              let fmt = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee else { return }

        let abl = AudioBufferList.allocate(maximumBuffers: 16)
        defer { free(abl.unsafeMutablePointer) }
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: abl.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: 16),
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block)
        guard status == noErr, let buf = abl.first, let data = buf.mData else { return }

        var p: Float = 0
        if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = data.assumingMemoryBound(to: Float.self)
            for i in 0..<n { p = max(p, abs(ptr[i])) }
        } else if asbd.mBitsPerChannel == 16 {
            let n = Int(buf.mDataByteSize) / MemoryLayout<Int16>.size
            let ptr = data.assumingMemoryBound(to: Int16.self)
            for i in 0..<n { p = max(p, abs(Float(ptr[i])) / 32768) }
        }
        peakLock.lock()
        peak = max(peak, p)
        peakLock.unlock()
    }
}
