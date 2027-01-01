import CoreImage
import UIKit

struct Monitoring: Equatable {
    var clipping = false
    var peaking = false
    var enabled: Bool { clipping || peaking }

    func overlay(_ image: CIImage) -> CIImage {
        let e = image.extent
        var result = image
        if peaking {
            let edges = image.clampedToExtent().applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 4])
                .cropped(to: e).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.35])
            let color = CIImage(color: CIColor(red: 0.1, green: 1, blue: 0.55, alpha: 1)).cropped(to: e)
            result = color.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputMaskImageKey: edges, kCIInputBackgroundImageKey: result])
        }
        if clipping {
            let bright = image.applyingFilter("CIMaximumComponent")
                .applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.96])
            if let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputWidth": 6, "inputSharpness": 1,
                "inputColor0": CIColor(red: 1, green: 0.1, blue: 0),
                "inputColor1": CIColor.black])?.outputImage {
                let pattern = stripes.transformed(by: CGAffineTransform(rotationAngle: .pi / 4)).cropped(to: e)
                result = pattern.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputMaskImageKey: bright, kCIInputBackgroundImageKey: result])
            }
        }
        return result.cropped(to: e)
    }
}

enum Feedback {
    static let key = "finnera.feedback"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static func selection() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func shutter() { if enabled { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } }
}
