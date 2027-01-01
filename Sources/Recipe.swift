import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO

enum StillEncoding: String, Codable, CaseIterable {
    case jpeg = "JPEG", heif = "HEIF", bayer = "RAW + JPEG", proRaw = "ProRAW + HEIF"
    var includesRAW: Bool { self == .bayer || self == .proRaw }
    var useHEIF: Bool { self == .heif || self == .proRaw }
}

struct FineAdjustments: Codable, Equatable {
    var brilliance = 0.0
    var brightness = 0.0
    var black = 0.0
    var saturation = 0.0
    var vibrance = 0.0
    var clarity = 0.0
    var reduction = 0.0
    var cropX = 0.0, cropY = 0.0, magnification = 1.0
    var radialEV = 0.0, radialX = 0.5, radialY = 0.5, radius = 0.36
    var grade = GradeMap()
}

struct Recipe: Codable, Equatable {
    var look: Look = .natural
    var strength = 1.0
    var tone = 0.0
    var chroma = 0.0
    var ratio: CGFloat?
    var portrait = PortraitSettings()
    var turns = 0
    var ev = 0.0, contrast = 1.0, highlights = 1.0, shadows = 0.0
    var temperature = 6500.0, tint = 0.0, sharpness = 0.0
    var grain = 0.0, vignette = 0.0, bloom = 0.0
    // Optional fields preserve pre-Studio recipes without flattening a user's existing edits.
    var adjustments: FineAdjustments?
    var encoding: StillEncoding?
    var seed: UInt32?
    var fine: FineAdjustments {
        get { adjustments ?? FineAdjustments() }
        set { adjustments = newValue == FineAdjustments() ? nil : newValue }
    }

    func cropRect(_ bounds: CGRect) -> CGRect {
        guard !bounds.isEmpty, !bounds.isInfinite else { return .zero }
        let base = ratio.map { Framing.crop(bounds, ratio: $0) } ?? bounds
        let scale = min(8, max(1, fine.magnification))
        let width = max(1, floor(base.width / scale))
        let height = max(1, floor(base.height / scale))
        let x = min(1, max(-1, fine.cropX))
        let y = min(1, max(-1, fine.cropY))
        return CGRect(x: bounds.minX + floor((bounds.width - width) * (1 + x) / 2),
                      y: bounds.minY + floor((bounds.height - height) * (1 - y) / 2),
                      width: width, height: height)
    }
    private func light(_ input: CIImage, fine: FineAdjustments) -> CIImage {
        var image = input
        if ev != 0 { image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
        if highlights != 1 || shadows != 0 || fine.brilliance != 0 {
            let highlight = min(1, max(0, highlights - fine.brilliance * 0.28))
            let shadow = min(1, max(-1, shadows + fine.brilliance * 0.42))
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": highlight, "inputShadowAmount": shadow])
        }
        if temperature != 6500 || tint != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: temperature, y: tint)])
        }
        if contrast != 1 || fine.brightness != 0 || fine.saturation != 0 || fine.brilliance != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: contrast + fine.brilliance * 0.08,
                kCIInputBrightnessKey: fine.brightness * 0.25,
                kCIInputSaturationKey: 1 + fine.saturation])
        }
        if fine.black != 0 {
            let amount = CGFloat(fine.black) * 0.15
            let coefficients = CIVector(x: -amount, y: 1 + 2 * amount, z: -amount, w: 0)
            image = image.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": coefficients, "inputGreenCoefficients": coefficients, "inputBlueCoefficients": coefficients])
        }
        if fine.vibrance != 0 { image = image.applyingFilter("CIVibrance", parameters: ["inputAmount": fine.vibrance]) }
        return image
    }
    private func color(_ input: CIImage, grade: GradeMap) -> CIImage {
        guard grade.active else { return input }
        let filter = CIFilter.colorCube()
        filter.inputImage = input.applyingFilter("CILinearToSRGBToneCurve")
        filter.cubeDimension = Float(GradeMap.dimension)
        filter.cubeData = grade.cube()
        return filter.outputImage?.applyingFilter("CISRGBToneCurveToLinear") ?? input
    }
    private func radial(_ input: CIImage, fine: FineAdjustments) -> CIImage {
        guard fine.radialEV != 0 else { return input }
        let bounds = input.extent
        let x = bounds.minX + min(1, max(0, fine.radialX)) * bounds.width
        let y = bounds.minY + (1 - min(1, max(0, fine.radialY))) * bounds.height
        let radius = min(bounds.width, bounds.height) * min(1.5, max(0.03, fine.radius))
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: x, y: y)
        gradient.radius0 = Float(radius * 0.36)
        gradient.radius1 = Float(radius)
        gradient.color0 = .white; gradient.color1 = .black
        guard let mask = gradient.outputImage?.cropped(to: bounds) else { return input }
        return input.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: fine.radialEV])
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: input])
    }
    func process(_ source: CIImage, portraitRenderer: PortraitRenderer? = nil) -> CIImage {
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let raw = source.oriented(orientations[(turns % 4 + 4) % 4])
        let bounds = cropRect(raw.extent)
        let frame = raw.cropped(to: bounds).transformed(by: .init(translationX: -bounds.minX, y: -bounds.minY))
        let detail = fine, output = frame.extent
        let unit = max(output.width, output.height) / 3000
        var image = portrait.enabled ? (portraitRenderer ?? PortraitRenderer()).render(frame, settings: portrait, live: false) : frame
        if detail.reduction > 0 {
            image = image.clampedToExtent().applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": detail.reduction * 0.08, "inputSharpness": 0.35]).cropped(to: output)
        }
        image = light(image, fine: detail)
        image = radial(image, fine: detail)
        image = look.process(image, strength: strength, tone: tone, chroma: chroma, seed: seed ?? 0)
        image = color(image, grade: detail.grade)
        if detail.clarity > 0 {
            image = image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: max(1, 16 * unit), kCIInputIntensityKey: detail.clarity * 0.8]).cropped(to: output)
        }
        if sharpness > 0 {
            image = image.clampedToExtent().applyingFilter("CISharpenLuminance",
                        parameters: [kCIInputSharpnessKey: sharpness]).cropped(to: output)
        }
        if vignette > 0 { image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: vignette]) }
        if bloom > 0 {
            image = image.clampedToExtent().applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: max(output.width, output.height) / 180, kCIInputIntensityKey: bloom]).cropped(to: output)
        }
        if grain > 0 { image = Emulsion.texture(image, digital: false, amount: grain, seed: (seed ?? 0) &+ 57) }
        return image.cropped(to: output)
    }

    func render(_ data: Data) -> Data? {
        guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        var changes = self
        changes.seed = nil; changes.encoding = nil
        if cropRect(raw.extent) == raw.extent { changes.ratio = nil }
        if strength == 0 || (look == .natural && tone == 0 && chroma == 0) {
            changes.look = .natural; changes.strength = 1; changes.chroma = 0; changes.tone = 0
        }
        if changes == Recipe() {
            if encoding == nil { return data }
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let type = source.flatMap { CGImageSourceGetType($0) } as String?
            if type == (encoding?.useHEIF == true ? "public.heic" : "public.jpeg") { return data }
        }
        let image = process(raw)
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.97]
        if encoding?.useHEIF == true {
            return Look.context.heifRepresentation(of: image, format: .RGBA8, colorSpace: Look.sRGB, options: options)
        }
        return Look.context.jpegRepresentation(of: image, colorSpace: Look.sRGB, options: options)
    }
}
