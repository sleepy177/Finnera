import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct StudioGeometryTests {
    static func main() {
        func contains(_ outside: CGRect, _ inside: CGRect, epsilon: CGFloat = 0.001) -> Bool {
            inside.minX >= outside.minX - epsilon && inside.minY >= outside.minY - epsilon &&
            inside.maxX <= outside.maxX + epsilon && inside.maxY <= outside.maxY + epsilon
        }
        let sensor = ZoomScale(minimum: 1, maximum: 14, multiplier: 0.5, switches: [2, 8], native: [2, 4, 20])
        assert(sensor.stops == [0.5, 1, 2, 4])
        assert(!sensor.isBoundary(2) && sensor.isSensorCrop(2) && !sensor.isSensorCrop(7))
        let panels: [CameraLayout.Panel?] = [nil, .styles, .color, .manual, .dial]
        var count = 0
        for screen in [(320, 488), (375, 559), (375, 724), (393, 759), (430, 840), (440, 860),
                       (480, 286), (568, 300), (667, 343), (768, 353), (860, 400)] {
            let size = CGSize(width: screen.0, height: screen.1)
            let bounds = CGRect(origin: .zero, size: size)
            for panel in panels {
                let layout = CameraLayout(size: size, open: panel)
                for ratio: CGFloat in [1, 0.75, 2.0 / 3, 9.0 / 16, 24.0 / 65] {
                    let frame = layout.viewport(ratio: ratio)
                    assert(contains(layout.stage, frame), "stage \(layout.stage) viewport \(frame) ratio \(ratio)")
                    assert(abs(frame.width / frame.height - (layout.side ? 1 / ratio : ratio)) < 0.001)
                    count += 1
                }
                let regions = [layout.shutter, layout.tools, layout.top, layout.stage, layout.panel].filter { !$0.isEmpty }
                for (index, region) in regions.enumerated() {
                    assert(contains(bounds, region))
                    for other in regions.dropFirst(index + 1) {
                        assert(other.intersection(region).isEmpty)
                    }
                }
                assert(min(layout.shutter.width, layout.shutter.height) >= StudioMetrics.shutter)
                assert(layout.top.width >= 5 * StudioMetrics.touch)
            }
        }
        assert(StudioMetrics.innerRadius + StudioMetrics.panelInset == StudioMetrics.panelRadius)
        let scale = ZoomScale(minimum: 1, maximum: 40, multiplier: 0.5, switches: [2, 10])
        assert(scale.lower == 0.5 && scale.upper == 20)
        assert(scale.stops == [0.5, 1, 2, 5] && !scale.isBoundary(2) && scale.isBoundary(5))
        assert(scale.snapped(1.98) == 2 && scale.snapped(1.8) == 1.8)
        assert(scale.bounded(.nan) == 0.5 && scale.bounded(50) == 20)
        assert(scale.drag(from: 1, horizontal: -100, fine: true) < scale.drag(from: 1, horizontal: -100, fine: false))
        assert(scale.pinch(from: 1, scale: 4) < 4 && scale.pinch(from: 1, scale: 4) > 2)
        print("Geometry passed • \(count) iPhone viewport cases, panel separation, orientation, logarithmic zoom and lens boundaries")
    }
}
