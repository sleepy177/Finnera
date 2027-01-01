import Vision
import CoreImage
import QuartzCore

struct PortraitSettings: Codable, Equatable {
    var skin = 0.0
    var blur = 0.0
    var enabled: Bool { skin > 0 || blur > 0 }
}

// One instance per serial processing queue. Cache only normalized geometry and
// the small segmentation buffer, never a full camera frame.
final class PortraitRenderer {
    private let segment = VNGeneratePersonSegmentationRequest()
    private let landmarks = VNDetectFaceLandmarksRequest()
    private var previous = PortraitSettings()
    private var last = -1.0
    private var aspect: CGFloat = 0
    private var people: CIImage?
    private var faces: [VNFaceObservation] = []

    private func update(_ input: CIImage, _ settings: PortraitSettings, live: Bool) {
        let now = CACurrentMediaTime()
        let ratio = input.extent.width / input.extent.height
        if live && now - last < 0.16 && previous == settings && aspect == ratio { return }
        last = now
        previous = settings
        aspect = ratio
        faces = []
        people = nil
        var requests: [VNRequest] = []
        if settings.skin > 0 { requests.append(landmarks) }
        if settings.blur > 0 {
            segment.qualityLevel = live ? .fast : .accurate
            segment.outputPixelFormat = kCVPixelFormatType_OneComponent8
            requests.append(segment)
        }
        let scale = min(1, (live ? 480 : 1600) / max(input.extent.width, input.extent.height))
        let normalized = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        do { try VNImageRequestHandler(ciImage: normalized, options: [:]).perform(requests) }
        catch { return }
        if settings.skin > 0 { faces = landmarks.results ?? [] }
        if settings.blur > 0, let mask = segment.results?.first?.pixelBuffer {
            let image = CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()])
            // An empty matte should leave scenery in focus.
            CVPixelBufferLockBaseAddress(mask, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(mask) else { return }
            let strideBytes = CVPixelBufferGetBytesPerRow(mask)
            for y in stride(from: 0, to: CVPixelBufferGetHeight(mask), by: 6) {
                for x in stride(from: 0, to: CVPixelBufferGetWidth(mask), by: 6) {
                    if base.load(fromByteOffset: y * strideBytes + x, as: UInt8.self) > 150 {
                        people = image
                        return
                    }
                }
            }
        }
    }

    private func oval(_ rect: CGRect, extent: CGRect) -> CIImage {
        let gradient = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": 0.62, "inputRadius1": 1.0,
            "inputColor0": CIColor.white, "inputColor1": CIColor.black])!
        return gradient.outputImage!.transformed(by: CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: rect.width / 2, y: rect.height / 2)).cropped(to: extent)
    }

    private func faceMask(_ face: VNFaceObservation, extent: CGRect) -> CIImage? {
        guard let landmarks = face.landmarks else { return nil }
        let box = face.boundingBox.applying(CGAffineTransform(translationX: extent.minX, y: extent.minY)
            .scaledBy(x: extent.width, y: extent.height))
        var mask = oval(box.insetBy(dx: 0, dy: -0.07 * box.height), extent: extent)
        for region in [landmarks.leftEye, landmarks.rightEye, landmarks.outerLips, landmarks.leftEyebrow, landmarks.rightEyebrow].compactMap({ $0 }) {
            var rect = CGRect.null
            for point in region.normalizedPoints {
                let p = CGPoint(x: box.minX + point.x * box.width, y: box.minY + point.y * box.height)
                rect = rect.union(CGRect(origin: p, size: CGSize(width: 1, height: 1)))
            }
            guard !rect.isNull else { continue }
            let protected = oval(rect.insetBy(dx: -box.width * 0.055, dy: -box.height * 0.05), extent: extent)
            mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [
                kCIInputBackgroundImageKey: protected.applyingFilter("CIColorInvert")])
        }
        return mask
    }

    func render(_ input: CIImage, settings: PortraitSettings, live: Bool) -> CIImage {
        guard settings.enabled else { return input }
        update(input, settings, live: live)
        let e = input.extent
        let unit = max(e.width, e.height) / 2000
        var result = input
        if settings.skin > 0, !faces.isEmpty {
            var mask = CIImage(color: .black).cropped(to: e)
            for face in faces.prefix(6) {
                guard let area = faceMask(face, extent: e) else { continue }
                mask = area.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            }
            let softened = input.clampedToExtent().applyingFilter("CINoiseReduction",
                parameters: ["inputNoiseLevel": 0.035, "inputSharpness": 0.48])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(0.6, unit * 1.3)])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.16]).cropped(to: e)
            let weight = mask.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: log2(settings.skin * 0.48)])
            result = softened.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: input, kCIInputMaskImageKey: weight])
        }
        if settings.blur > 0, let matte = people {
            let mask = matte.transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)
                .scaledBy(x: e.width / matte.extent.width, y: e.height / matte.extent.height))
                .clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(1, unit * 2)])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, unit * 1.6)]).cropped(to: e)
            let backdrop = result.clampedToExtent().applyingFilter("CIGaussianBlur",
                parameters: [kCIInputRadiusKey: CGFloat(settings.blur) * 22 * unit]).cropped(to: e)
            result = result.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: mask])
        }
        return result.cropped(to: e)
    }
}
