import Foundation

/// A display-referred SDR transform. Both the editor and export convert from linear sRGB
/// exactly once on either side of this cube. All public controls are bounded below.
struct GradeMap: Codable, Equatable {
    struct Band: Codable, Equatable {
        var hue = 0.0
        var saturation = 0.0
        var lightness = 0.0
    }
    struct Curve: Codable, Equatable {
        var shadows = 0.0
        var middle = 0.0
        var lights = 0.0
        func map(_ x: Double) -> Double {
            // Adjacent control points stay ordered, even at opposite limits.
            let index = min(3, max(0, Int(x * 4)))
            let f = x * 4 - Double(index)
            let a = 0.25 + min(0.12, max(-0.12, shadows))
            let b = 0.50 + min(0.12, max(-0.12, middle))
            let c = 0.75 + min(0.12, max(-0.12, lights))
            switch index {
            case 0: return f * a
            case 1: return a + f * (b - a)
            case 2: return b + f * (c - b)
            default: return c + f * (1 - c)
            }
        }
    }
    static let centers = [0.0, 30, 60, 120, 180, 240, 300]
    static let dimension = 33
    var bands: [Int: Band] = [:]
    var curves: [Int: Curve] = [:]
    var shadowHue = 220.0
    var shadowAmount = 0.0
    var highlightHue = 42.0
    var highlightAmount = 0.0
    var balance = 0.0

    var active: Bool {
        !bands.isEmpty || !curves.isEmpty || shadowAmount > 0 || highlightAmount > 0
    }
    subscript(band index: Int) -> Band {
        get { bands[index] ?? Band() }
        set { bands[index] = newValue == Band() ? nil : newValue }
    }
    subscript(curve index: Int) -> Curve {
        get { curves[index] ?? Curve() }
        set { curves[index] = newValue == Curve() ? nil : newValue }
    }

    typealias RGB = SIMD3<Double>
    private static func unit(_ value: Double) -> Double { min(1, max(0, value.isFinite ? value : 0)) }
    static func hueRGB(_ degrees: Double) -> RGB {
        let h = degrees.isFinite ? degrees.truncatingRemainder(dividingBy: 360) / 60 : 0
        func k(_ offset: Double) -> Double {
            let distance = (h + offset + 6).truncatingRemainder(dividingBy: 6)
            return unit(abs(distance - 3) - 1)
        }
        return RGB(k(0), k(4), k(2))
    }
    private func colorMix(_ rgb: RGB) -> RGB {
        let low = min(rgb.x, rgb.y, rgb.z), high = max(rgb.x, rgb.y, rgb.z)
        let width = high - low
        guard width > 0.000001 else { return rgb }
        var h: Double
        if high == rgb.x { h = (rgb.y - rgb.z) / width }
        else if high == rgb.y { h = 2 + (rgb.z - rgb.x) / width }
        else { h = 4 + (rgb.x - rgb.y) / width }
        h = h < 0 ? (h + 6) * 60 : h * 60
        let l = (high + low) * 0.5
        let s = width / max(0.000001, 1 - abs(2 * l - 1))
        let i = Self.centers.lastIndex(where: { $0 <= h }) ?? 0
        let j = (i + 1) % Self.centers.count
        let right = j == 0 ? 360 : Self.centers[j]
        let fraction = (h - Self.centers[i]) / (right - Self.centers[i])
        let mix = fraction * fraction * (3 - 2 * fraction)
        let a = self[band: i], b = self[band: j]
        func interpolated(_ x: Double, _ y: Double) -> Double { x + mix * (y - x) }
        let hue = h + interpolated(a.hue, b.hue)
        let saturation = Self.unit(s * (1 + interpolated(a.saturation, b.saturation)))
        let lightness = Self.unit(l + interpolated(a.lightness, b.lightness) * 0.22 * min(1, width * 5))
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        return Self.hueRGB(hue) * chroma + (lightness - chroma * 0.5)
    }
    func transform(_ rgb: RGB) -> RGB {
        var c = bands.isEmpty ? rgb : colorMix(rgb)
        if !curves.isEmpty {
            let master = self[curve: 0]
            for i in 0..<3 { c[i] = self[curve: i + 1].map(master.map(Self.unit(c[i]))) }
        }
        if shadowAmount > 0 || highlightAmount > 0 {
            let y = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
            let t = Self.unit(y + balance * 0.35)
            let roll = t * t * (3 - 2 * t)
            let shadow = (Self.hueRGB(shadowHue) - 0.5) * (1 - roll) * shadowAmount
            let light = (Self.hueRGB(highlightHue) - 0.5) * roll * highlightAmount
            // Taper at black and white rather than staining both endpoints.
            c += (shadow + light) * (y * (1 - y) * 1.12)
        }
        return RGB(Self.unit(c.x), Self.unit(c.y), Self.unit(c.z))
    }
    func cube() -> Data {
        let dimension = Self.dimension
        let unit = 1 / Double(dimension - 1)
        var values = [Float]()
        values.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension {
            for g in 0..<dimension {
                for r in 0..<dimension {
                    let mapped = transform(RGB(Double(r), Double(g), Double(b)) * unit)
                    values.append(Float(mapped.x)); values.append(Float(mapped.y)); values.append(Float(mapped.z))
                    values.append(1)
                }
            }
        }
        return values.withUnsafeBytes { Data($0) }
    }
}

/// One history entry per finished gesture, including resets and changes of tools.
struct EditHistory<State: Equatable> {
    private(set) var undo: [State] = []
    private(set) var redo: [State] = []
    private var start: State?
    var limit = 80
    mutating func begin(_ state: State) { if start == nil { start = state } }
    mutating func finish(_ state: State) {
        defer { start = nil }
        guard let start, start != state else { return }
        undo.append(start)
        if undo.count > limit { undo.removeFirst(undo.count - limit) }
        redo.removeAll()
    }
    mutating func previous(_ state: State) -> State {
        finish(state)
        guard let item = undo.popLast() else { return state }
        redo.append(state)
        return item
    }
    mutating func next(_ state: State) -> State {
        finish(state)
        guard let item = redo.popLast() else { return state }
        undo.append(state)
        return item
    }
}
