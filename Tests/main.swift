import Foundation
import CoreGraphics

for size in [CGSize(width: 4032, height: 3024), CGSize(width: 3024, height: 4032),
             CGSize(width: 1179, height: 2556), CGSize(width: 6144, height: 4608)] {
    let bounds = CGRect(origin: CGPoint(x: 17, y: 5), size: size)
    assert(Framing.fit(size, ratio: nil) == size)
    for ratio: CGFloat in [1, 3/4, 2/3, 9/16, 24/65] {
        let rect = Framing.crop(bounds, ratio: ratio)
        assert(bounds.contains(rect))
        assert(abs(rect.midX - bounds.midX) <= 0.5 && abs(rect.midY - bounds.midY) <= 0.5)
        let short = min(rect.width, rect.height), long = max(rect.width, rect.height)
        assert(abs(short - long * ratio) < 1)
        if ratio == 24/65 { assert(short * 65 == long * 24) }
    }
}
print("Framing tests passed")
