import Foundation

@main struct GradeMapTests {
    static func main() throws {
        typealias RGB = GradeMap.RGB
        let identity = GradeMap()
        precondition(!identity.active)
        var grade = identity
        for band in GradeMap.centers.indices {
            var isolate = GradeMap()
            isolate[band: band].hue = 24
            let source = GradeMap.hueRGB(GradeMap.centers[band])
            precondition(source != isolate.transform(source))
            precondition(isolate.transform(RGB(repeating: 0.3)) == RGB(repeating: 0.3))
            grade[band: band] = .init(hue: Double(band - 3) * 8, saturation: 0.25, lightness: -0.12)
        }
        for channel in 0...3 {
            let curve = GradeMap.Curve(shadows: 0.12, middle: -0.12, lights: 0.12)
            precondition(curve.map(0) == 0 && curve.map(1) == 1)
            var previous = 0.0
            for i in 0...4096 {
                let value = curve.map(Double(i) / 4096)
                precondition(value >= previous)
                previous = value
            }
            grade[curve: channel] = curve
        }
        grade.shadowAmount = 0.7
        grade.highlightAmount = 0.55
        precondition(grade.transform(.zero) == .zero)
        precondition(grade.transform(RGB(repeating: 1)) == RGB(repeating: 1))
        let encoded = try PropertyListEncoder().encode(grade)
        let roundTrip = try PropertyListDecoder().decode(GradeMap.self, from: encoded)
        precondition(grade == roundTrip)
        let start = Date()
        let cube = grade.cube()
        let elapsed = Date().timeIntervalSince(start)
        let n = GradeMap.dimension
        precondition(cube.count == n * n * n * 16)
        cube.withUnsafeBytes { raw in
            for (i, value) in raw.bindMemory(to: Float.self).enumerated() {
                precondition(value.isFinite && (0...1).contains(value))
                if i % 4 == 3 { precondition(value == 1) }
            }
        }
        var history = EditHistory<GradeMap>()
        history.begin(identity)
        history.begin(grade)
        history.finish(grade)
        precondition(history.undo.count == 1)
        let previous = history.previous(grade)
        precondition(previous == identity && history.next(previous) == grade)
        _ = history.previous(grade)
        history.begin(identity); history.finish(roundTrip)
        precondition(history.redo.isEmpty)
        print("Grade passed • 7 hue ranges, 4 monotonic curves, bounded \(n * n * n) nodes, recipe/history round trip")
        print("One synthetic cube (host only):", String(format: "%.2f ms", elapsed * 1000))
    }
}
