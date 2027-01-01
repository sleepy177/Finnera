import AVFoundation
import Vision
import CoreImage

enum CaptureStack: String, CaseIterable {
    case single = "标准", hdr = "HDR", night = "夜景"
    func settings(device: AVCaptureDevice) -> AVCapturePhotoBracketSettings? {
        guard self != .single else { return nil }
        let low = max(-1.5, device.minExposureTargetBias)
        let high = min(1.0, device.maxExposureTargetBias)
        guard self == .night || (low < 0 && high > 0) else { return nil }
        let biases: [Float] = self == .night ? [0, 0, 0] : [0, low, high]
        return AVCapturePhotoBracketSettings(rawPixelFormatType: 0,
            processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg],
            bracketedSettings: biases.map { AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0) })
    }
}

struct ExposureFrame {
    let data: Data
    let bias: Float
    var image: CIImage? { CIImage(data: data, options: [.applyOrientationProperty: true]) }
}

enum Fusion {
    private static func align(_ other: CIImage, to anchor: CIImage) -> CIImage? {
        guard anchor.extent == other.extent else { return nil }
        let scale = min(1, 960 / max(anchor.extent.width, anchor.extent.height))
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let request = VNTranslationalImageRegistrationRequest(targetedCIImage: other.transformed(by: transform), options: [:])
        do { try VNImageRequestHandler(ciImage: anchor.transformed(by: transform), options: [:]).perform([request]) }
        catch { return nil }
        guard let observation = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        let delta = observation.alignmentTransform
        let x = delta.tx / scale, y = delta.ty / scale
        guard abs(x) < anchor.extent.width * 0.04, abs(y) < anchor.extent.height * 0.04 else { return nil }
        return other.transformed(by: CGAffineTransform(translationX: x, y: y))
            .composited(over: anchor).cropped(to: anchor.extent)
    }

    private static func mono(_ image: CIImage, gain: CGFloat, offset: CGFloat = 0) -> CIImage {
        let row = CIVector(x: 0.2126 * gain, y: 0.7152 * gain, z: 0.0722 * gain, w: 0)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row, "inputGVector": row, "inputBVector": row,
            "inputBiasVector": CIVector(x: offset, y: offset, z: offset, w: 0)])
            .applyingFilter("CIColorClamp")
    }

    static func combine(_ frames: [ExposureFrame], mode: CaptureStack) -> CIImage? {
        guard let anchor = frames.first?.image else { return nil }
        var result = anchor
        var count = 1
        for frame in frames.dropFirst() {
            guard let other = frame.image, let aligned = align(other, to: anchor) else { continue }
            let normalized = aligned.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -frame.bias])
                .applyingFilter("CIColorClamp")
            let difference = normalized.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: anchor])
            let stability = mono(difference, gain: mode == .night ? -12 : -3, offset: 1)
            let weight: CIImage
            if mode == .night {
                weight = mono(stability, gain: 1 / CGFloat(count + 1))
            } else {
                // Underexposure restores bright areas, overexposure lifts shadows.
                let zone = frame.bias < 0 ? mono(anchor, gain: 1.8, offset: -0.65) : mono(anchor, gain: -4, offset: 0.9)
                weight = mono(zone.applyingFilter("CIMultiplyCompositing",
                    parameters: [kCIInputBackgroundImageKey: stability]), gain: 0.52)
            }
            let restored = aligned.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -frame.bias * 0.65])
            result = restored.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: weight])
            count += 1
        }
        guard count > 1 else { return nil }
        if mode == .night {
            result = result.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.03, "inputSharpness": 0.42])
        }
        return result.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputHighlightAmount": 0.82, "inputShadowAmount": mode == .night ? 0.32 : 0.14]).cropped(to: anchor.extent)
    }
}
