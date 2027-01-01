import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Point sizes. All positions are relative to the safe content region of this window.
enum StudioMetrics {
    static let touch: CGFloat = 44
    static let shutter: CGFloat = 72
    static let unit: CGFloat = 4
    static let gap: CGFloat = 8
    static let margin: CGFloat = 12
    static let panelRadius: CGFloat = 24
    static let panelInset: CGFloat = 12
    static var innerRadius: CGFloat { panelRadius - panelInset }
    static let rail: CGFloat = shutter + 2 * gap
}

struct CameraLayout {
    enum Panel: Equatable { case styles, color, manual, dial }
    let top: CGRect
    let stage: CGRect
    let tools: CGRect
    let shutter: CGRect
    let panel: CGRect
    let side: Bool

    init(size: CGSize, open: Panel?) {
        let w = max(1, size.width), h = max(1, size.height)
        let edge = StudioMetrics.margin
        side = w > h && w >= 454
        let bar = min(52, h * 0.2)
        let dock = min(StudioMetrics.rail, h * 0.29)
        let row = min(52, h * 0.2)
        let usable = max(1, w - (side ? StudioMetrics.rail + edge : 0))
        top = CGRect(x: edge, y: 0, width: max(1, usable - 2 * edge), height: bar)
        let bottom = h - row - (side ? 0 : dock)
        tools = CGRect(x: edge, y: h - row, width: max(1, usable - 2 * edge), height: row)
        shutter = side
            ? CGRect(x: usable, y: edge, width: StudioMetrics.rail, height: max(1, h - 2 * edge))
            : CGRect(x: edge, y: bottom, width: max(1, w - 2 * edge), height: dock)
        let free = max(1, bottom - bar)
        if side {
            let panelWidth = open == nil ? 0 : min(316, max(214, usable * 0.46))
            let stageWidth = max(1, usable - panelWidth)
            panel = CGRect(x: stageWidth, y: bar, width: panelWidth, height: free)
            stage = CGRect(x: 0, y: bar, width: stageWidth, height: free)
        } else {
            let requested: CGFloat
            switch open {
            case .styles: requested = 202
            case .color: requested = 192
            case .manual: requested = 214
            case .dial: requested = 96
            case nil: requested = 0
            }
            let amount = min(requested, max(0, free - 128))
            let width = min(440, max(1, usable - 2 * edge))
            panel = CGRect(x: (usable - width) / 2, y: bottom - amount, width: width, height: amount)
            stage = CGRect(x: 0, y: bar, width: usable, height: free - amount)
        }
    }

    /// Opening a panel may make the stage wider than it is tall. That is not a device rotation.
    func viewport(ratio: CGFloat?) -> CGRect {
        let frame = Framing.fit(stage.size, ratio: ratio, landscape: side)
        return CGRect(x: stage.midX - frame.width / 2, y: stage.midY - frame.height / 2,
                      width: frame.width, height: frame.height)
    }
}

struct ZoomScale {
    let lower: CGFloat
    let upper: CGFloat
    let stops: [CGFloat]
    let lensBoundaries: [CGFloat]
    let sensorCrops: [CGFloat]

    init(minimum: CGFloat, maximum: CGFloat, multiplier: CGFloat, switches: [CGFloat], native: [CGFloat] = []) {
        let scale = multiplier.isFinite && multiplier > 0 ? multiplier : 1
        let low = max(0.01, minimum * scale), high = max(low, maximum * scale)
        let bounds = [low] + switches.map { $0 * scale }.filter { $0.isFinite && $0 >= low && $0 <= high }
        lower = low; upper = high
        lensBoundaries = Array(Set(bounds)).sorted()
        let crops = native.map { $0 * scale }.filter { $0.isFinite && $0 > low && $0 <= high }
        sensorCrops = Array(Set(crops)).sorted()
        let common = [CGFloat(1), 2].filter { (low...high).contains($0) }
        stops = Array(Set(bounds + crops + common)).sorted()
    }
    func isBoundary(_ value: CGFloat) -> Bool {
        lensBoundaries.contains { abs(log(max(0.01, value) / $0)) < 0.008 }
    }
    func isSensorCrop(_ value: CGFloat) -> Bool {
        sensorCrops.contains { abs(log(max(0.01, value) / $0)) < 0.008 }
    }
    func bounded(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(upper, max(lower, value)) : lower
    }
    func snapped(_ value: CGFloat) -> CGFloat {
        let limited = bounded(value)
        if let stop = LensZoom.nearest(limited, stops: stops), abs(log(limited / stop)) < 0.038 { return stop }
        return limited
    }
    func drag(from value: CGFloat, horizontal: CGFloat, fine: Bool) -> CGFloat {
        bounded(value * exp(-horizontal / (fine ? 540 : 160)))
    }
    func pinch(from value: CGFloat, scale: CGFloat) -> CGFloat {
        bounded(value * exp(log(max(0.01, scale)) * 0.82))
    }
}
