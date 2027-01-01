import AVFoundation
import CoreImage
import ImageIO

struct CaptureLens: Identifiable, Equatable {
    let id: String
    let name: String
    static func devices(_ position: AVCaptureDevice.Position) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera,
               .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
            : [.builtInWideAngleCamera, .builtInUltraWideCamera]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position).devices
    }
    init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        switch device.deviceType {
        case .builtInUltraWideCamera: name = "超广角"
        case .builtInWideAngleCamera: name = "广角"
        case .builtInTelephotoCamera: name = "长焦"
        default: name = device.isVirtualDevice ? "自动切换镜头" : device.localizedName
        }
    }
}

/// Settings are derived again on the capture queue immediately before each shutter.
struct StillPlan {
    let codec: StillEncoding
    let mode: CaptureStack
    let flash: Bool
    let live: Bool
    let burst: Bool
    let largest: Bool
    let recipe: Recipe

    static func formats(_ output: AVCapturePhotoOutput) -> [StillEncoding] {
        let codecs = output.availablePhotoCodecTypes
        let raw = output.availableRawPhotoPixelFormatTypes
        var supported = [StillEncoding]()
        if codecs.contains(.jpeg) { supported.append(.jpeg) }
        if codecs.contains(.hevc) { supported.append(.heif) }
        if codecs.contains(.jpeg), raw.contains(where: AVCapturePhotoOutput.isBayerRAWPixelFormat) {
            supported.append(.bayer)
        }
        if codecs.contains(.hevc), output.isAppleProRAWEnabled,
           raw.contains(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat) {
            supported.append(.proRaw)
        }
        return supported
    }

    static func sizes(_ device: AVCaptureDevice) -> [CMVideoDimensions] {
        device.activeFormat.supportedMaxPhotoDimensions.filter { $0.width > 0 && $0.height > 0 }
            .sorted { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }
    }

    func settings(output: AVCapturePhotoOutput, device: AVCaptureDevice) -> AVCapturePhotoSettings? {
        guard Self.formats(output).contains(codec) else { return nil }
        if mode != .single {
            guard !live, !flash, !burst, !codec.includesRAW, output.maxBracketedCapturePhotoCount >= 3 else { return nil }
            return mode.settings(device: device)
        }
        let processed = [AVVideoCodecKey: codec.useHEIF ? AVVideoCodecType.hevc : AVVideoCodecType.jpeg]
        let settings: AVCapturePhotoSettings
        if codec.includesRAW {
            guard !live, !flash, !burst, let pixelFormat = output.availableRawPhotoPixelFormatTypes.first(where: {
                codec == .bayer ? AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
                    : AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }) else { return nil }
            settings = AVCapturePhotoSettings(rawPixelFormatType: pixelFormat, processedFormat: processed)
            settings.photoQualityPrioritization = codec == .bayer ? .speed : .balanced
        } else {
            settings = AVCapturePhotoSettings(format: processed)
            settings.photoQualityPrioritization = burst ? .balanced : .quality
        }
        if largest && !live && !burst && codec != .bayer,
           let size = Self.sizes(device).last, size.width <= output.maxPhotoDimensions.width,
           size.height <= output.maxPhotoDimensions.height {
            settings.maxPhotoDimensions = size
        }
        if live {
            guard output.isLivePhotoCaptureEnabled, output.isLivePhotoCaptureSupported, !burst else { return nil }
            settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        }
        if flash {
            guard output.supportedFlashModes.contains(.on), device.isFlashAvailable else { return nil }
            settings.flashMode = .on
        }
        return settings
    }
}

struct StillResult {
    var frames: [ExposureFrame] = []
    var raw: Data?
    var motion: URL?
    var error: Error?
    var anchor: Data? { frames.min { abs($0.bias) < abs($1.bias) }?.data }

    func process(_ plan: StillPlan, original: Data) -> (image: Data, recipe: Recipe, fusion: Data?, notice: String) {
        let rawMissing = plan.codec.includesRAW && raw == nil
        if plan.live {
            let notice = motion == nil ? "实况视频不可用，已保留照片" : "实况照片已拍摄"
            return (original, Recipe(), nil, notice)
        }
        var fusion: Data?
        var notice = error?.localizedDescription ?? ""
        if plan.mode != .single {
            if frames.count == 3, let combined = Fusion.combine(frames.sorted { abs($0.bias) < abs($1.bias) }, mode: plan.mode) {
                // Store the aligned high-bit-depth master losslessly. Only the final delivery is compressed.
                fusion = Look.context.pngRepresentation(of: combined, format: .RGBA16, colorSpace: Look.sRGB, options: [:])
            }
            if fusion == nil { notice = "无法可靠合成，已保留单帧" }
        }
        var recipe = plan.recipe
        if rawMissing {
            recipe.encoding = plan.codec.useHEIF ? .heif : .jpeg
            notice = "未能获取 DNG，已保留相机成片"
        }
        if anchor == nil, raw != nil { notice = "相机未提供成片，已保留 DNG" }
        guard let image = recipe.render(fusion ?? original) else {
            return (original, Recipe(), nil, "处理失败，已保留原片")
        }
        return (image, recipe, fusion, notice)
    }
}

/// One delegate per exposure. Requests cannot reuse a previous DNG, motion file or bracket.
final class StillRequest: NSObject, AVCapturePhotoCaptureDelegate {
    private let lock = NSLock()
    private var result = StillResult()
    private let fired: () -> Void
    private let progress: (Int) -> Void
    private let completed: (StillResult) -> Void
    init(fired: @escaping () -> Void, progress: @escaping (Int) -> Void, completed: @escaping (StillResult) -> Void) {
        self.fired = fired
        self.progress = progress
        self.completed = completed
    }
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        fired()
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        lock.lock()
        defer { lock.unlock() }
        if let error { result.error = error }
        guard let data, !data.isEmpty else { return }
        if photo.isRawPhoto { result.raw = data; return }
        let bias = (photo.bracketSettings as? AVCaptureAutoExposureBracketedStillImageSettings)?.exposureTargetBias ?? 0
        result.frames.append(ExposureFrame(data: data, bias: bias))
        progress(result.frames.count)
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
                     duration: CMTime, photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        if let error { result.error = error } else { result.motion = outputFileURL }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        lock.lock()
        if let error { result.error = error }
        let snapshot = result
        lock.unlock()
        completed(snapshot)
    }
}
