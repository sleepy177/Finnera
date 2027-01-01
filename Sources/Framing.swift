import Foundation
import CoreGraphics

enum Framing {
    // Ratios are short side / long side, independent of device orientation.
    static func fit(_ size: CGSize, ratio: CGFloat?) -> CGSize {
        guard let ratio, ratio > 0 else { return size }
        let aspect = size.width > size.height ? 1 / ratio : ratio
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
