import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum Framing {
    // Ratios are short side / long side, independent of device orientation.
    static func fit(_ size: CGSize, ratio: CGFloat?, landscape: Bool? = nil) -> CGSize {
        guard let ratio, ratio.isFinite, ratio > 0 else { return size }
        let aspect = (landscape ?? (size.width > size.height)) ? 1 / ratio : ratio
        let width = min(size.width, size.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    static func crop(_ extent: CGRect, ratio: CGFloat) -> CGRect {
        var size = fit(extent.size, ratio: ratio)
        if abs(ratio - 24.0 / 65) < 0.000001, max(size.width, size.height) >= 65 {
            let unit = floor(max(size.width, size.height) / 65)
            size = extent.width > extent.height
                ? CGSize(width: 65 * unit, height: 24 * unit)
                : CGSize(width: 24 * unit, height: 65 * unit)
        }
        size.width = floor(size.width + 0.000001)
        size.height = floor(size.height + 0.000001)
        return CGRect(x: floor(extent.midX - size.width / 2), y: floor(extent.midY - size.height / 2),
                      width: size.width, height: size.height)
    }
}

extension Framing {
    /// PiP positions are fractions of the available travel, not screen points.
    static func inset(in area: CGRect, anchor: CGPoint, scale: CGFloat, landscape: Bool) -> CGRect {
        guard area.width > 0, area.height > 0 else { return .zero }
        let aspect: CGFloat = landscape ? 4 / 3 : 3 / 4
        let preferred = max(96, min(182, area.width * 0.32)) * scale
        let width = min(area.width, area.height * aspect, preferred)
        let height = width / aspect
        let x = area.minX + (area.width - width) * min(1, max(0, anchor.x))
        let y = area.minY + (area.height - height) * min(1, max(0, anchor.y))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Limits are reported in hardware units, while the controls use wide = 1×.
enum LensZoom {
    static func factor(_ requested: CGFloat, scale: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        min(max(requested * scale, minimum), maximum)
    }

    static func nearest(_ value: CGFloat, stops: [CGFloat]) -> CGFloat? {
        guard value > 0 else { return nil }
        return stops.filter { $0 > 0 }.min { abs(log(value / $0)) < abs(log(value / $1)) }
    }
}

/// Choose once when the pinch begins, even if the fingers cross a border.
enum DualPinchTarget {
    case rearLens, frontLens, insetSize

    static func select(split: Bool, swapped: Bool, onSecondary: Bool) -> Self {
        if onSecondary && !split { return .insetSize }
        return swapped != onSecondary ? .frontLens : .rearLens
    }
}
