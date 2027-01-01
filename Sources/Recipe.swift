import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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

struct PortraitSettings: Codable, Equatable {
    var skin = 0.0
    var blur = 0.0
    var enabled: Bool { skin > 0 || blur > 0 }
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
}
