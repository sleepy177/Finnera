import CoreImage

enum Emulsion {
    private static let noise = CIFilter(name: "CIRandomGenerator")?.outputImage
    static func texture(_ input: CIImage, digital: Bool, amount: CGFloat, seed: UInt32 = 0) -> CIImage {
        guard amount.isFinite, amount > 0 else { return input }
        let amount = min(1, amount)
        let bounds = input.extent
        let scale = max(bounds.width, bounds.height) / 3000
        var base = input
        if digital {
            base = base.clampedToExtent().applyingFilter("CISharpenLuminance",
                parameters: [kCIInputSharpnessKey: 0.32 * amount]).cropped(to: bounds)
            // Only bright sensor sites contribute to the spill.
            let spill = base.applyingFilter("CIColorMatrix", parameters: [
                "inputBiasVector": CIVector(x: -0.73, y: -0.76, z: -0.7, w: 0)
            ]).applyingFilter("CIColorClamp").clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, 4 * scale)])
                .cropped(to: bounds).applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount * 0.48)])
            base = spill.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: base])
        }
        guard let noise else { return base }
        // Linear luminance. Film peaks in midtones, CCD chroma falls off toward highlights.
        let weights = digital ? CIVector(x: 1, y: -3, z: 3, w: -1) : CIVector(x: 0.12, y: 3.4, z: -3.4, w: 0)
        let mask = base.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": weights, "inputGreenCoefficients": weights, "inputBlueCoefficients": weights])
            .applyingFilter("CIColorClamp")
        let pitch = max(1, scale * (digital ? 1.7 : 1.18))
        // The phase belongs to the exposure. Reopening the same edit does not roll new grain.
        let phaseX = CGFloat(seed & 0xffff) / 64
        let phaseY = CGFloat(seed >> 16) / 64
        let grain = noise.transformed(by: CGAffineTransform(scaleX: pitch, y: pitch)
            .translatedBy(x: phaseX, y: phaseY))
            .cropped(to: bounds)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: digital ? 1.2 : 0.06])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: amount * (digital ? 0.13 : 0.16))])
        let textured = grain.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: base])
        return textured.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask]).cropped(to: bounds)
    }
}
