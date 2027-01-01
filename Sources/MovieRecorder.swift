import AVFoundation
import CoreImage

// All operations, including audio delivery, are serialized on Camera.previewQueue.
final class MovieRecorder {
    private let writer: AVAssetWriter
    private let codec: AVVideoCodecType
    private let sound: Bool
    private var audio: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var size = CGSize.zero
    private var first: CMTime?
    private var last: CMTime?
    private var skipped = CMTime.zero
    private var resuming = false
    var paused = false {
        didSet { if oldValue && !paused && last != nil { resuming = true } }
    }
    var elapsed: Double {
        guard let last, let first else { return 0 }
        return (last - first).seconds
    }
    enum Failure: LocalizedError {
        case format, write, empty
        var errorDescription: String? {
            switch self {
            case .format: return "当前配置不支持所选编码或音轨"
            case .write: return "录像写入失败，请检查存储空间"
            case .empty: return "录像没有有效画面"
            }
        }
    }
    init(url: URL, hevc: Bool, sound: Bool) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        codec = hevc ? .hevc : .h264
        self.sound = sound
    }

    private func begin(_ image: CIImage, time: CMTime) throws {
        size = image.extent.size
        let width = Int(size.width), height = Int(size.height)
        let settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Failure.format }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw Failure.format }
        writer.add(video)
        if sound {
            let mic = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
            mic.expectsMediaDataInRealTime = true
            guard writer.canAdd(mic) else { throw Failure.format }
            writer.add(mic)
            audio = mic
        }
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        guard writer.startWriting() else { throw writer.error ?? Failure.write }
        writer.startSession(atSourceTime: time)
        first = time
    }

    func append(_ image: CIImage, time: CMTime, context: CIContext) throws {
        guard !paused, time.isNumeric else { return }
        if first == nil { try begin(image, time: time) }
        guard writer.status == .writing, let adaptor, let pool = adaptor.pixelBufferPool else {
            throw writer.error ?? Failure.write
        }
        guard adaptor.assetWriterInput.isReadyForMoreMediaData else { return }
        if resuming, let last {
            skipped = CMTimeMaximum(skipped, time - last - CMTime(value: 1, timescale: 30))
            resuming = false
        }
        let stamp = time - skipped
        if let last, stamp <= last { return }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &destination) == kCVReturnSuccess,
              let destination else { throw Failure.write }
        let factor = min(size.width / image.extent.width, size.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        let centered = scaled.transformed(by: CGAffineTransform(translationX: size.width / 2 - scaled.extent.midX,
                                                              y: size.height / 2 - scaled.extent.midY))
        let bounds = CGRect(origin: .zero, size: size)
        context.render(centered.composited(over: CIImage(color: .black).cropped(to: bounds)),
                       to: destination, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        guard adaptor.append(destination, withPresentationTime: stamp) else { throw writer.error ?? Failure.write }
        last = stamp
    }

    func appendAudio(_ sample: CMSampleBuffer) throws {
        guard !paused, !resuming, let first, let audio, audio.isReadyForMoreMediaData else { return }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sample) - skipped
        guard stamp >= first else { return }
        var timing = CMSampleTimingInfo()
        var copy: CMSampleBuffer?
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { throw Failure.write }
        timing.presentationTimeStamp = stamp
        if timing.decodeTimeStamp.isNumeric { timing.decodeTimeStamp = timing.decodeTimeStamp - skipped }
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
              sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr, let copy, audio.append(copy)
        else { throw writer.error ?? Failure.write }
    }

    func finish(_ completion: @escaping (Error?) -> Void) {
        guard last != nil, writer.status == .writing else {
            if writer.status == .writing { writer.cancelWriting() }
            completion(writer.error ?? Failure.empty)
            return
        }
        adaptor?.assetWriterInput.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [writer] in
            completion(writer.status == .completed ? nil : (writer.error ?? Failure.write))
        }
    }
}
