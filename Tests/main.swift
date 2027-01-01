import Foundation
import CoreGraphics

for size in [CGSize(width: 4032, height: 3024), CGSize(width: 3024, height: 4032),
             CGSize(width: 1179, height: 2556), CGSize(width: 6144, height: 4608)] {
    let bounds = CGRect(origin: CGPoint(x: 17, y: 5), size: size)
    assert(Framing.fit(size, ratio: nil) == size)
    let ratios: [CGFloat] = [1, 0.75, 0.6666666666666666, 0.5625, 0.36923076923076925]
    for ratio in ratios {
        let rect = Framing.crop(bounds, ratio: ratio)
        assert(bounds.contains(rect))
        assert(abs(rect.midX - bounds.midX) <= 0.5 && abs(rect.midY - bounds.midY) <= 0.5)
        let short = min(rect.width, rect.height), long = max(rect.width, rect.height)
        assert(abs(short - long * ratio) < 1)
        if ratio == ratios.last! { assert(short * 65 == long * 24) }
    }
}
print("Framing tests passed")
