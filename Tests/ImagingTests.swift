import Foundation
import CoreImage
import ImageIO

/// The chart is a deterministic signal, not a portrait or a screenshot.
/// 8 strips × 16 scanlines. The gray strip includes all 256 code values.
private enum Chart {
    static let width = 256, height = 128
    static let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    static let colors: [[Int]] = [
        [0x482B21, 0x794733, 0x995C48, 0xB77A5C, 0xC68565, 0xD89C7C, 0xE7B290, 0xF6CEB4], // skin swatches
        [0x061914, 0x113F2E, 0x275339, 0x609B55, 0xB6BB6C, 0xC6AF73, 0x706754, 0xBBB69B], // landscape
        [0x0E2360, 0x163D8E, 0x1B60B5, 0x449CD9, 0x7EBFE5, 0xB2D6EF, 0xC5DAF0, 0xE9F6FA], // sky
        [0x010103, 0x060913, 0x0A0C13, 0x111123, 0x202536, 0x4C2646, 0xAB5826, 0xFAD59C], // night
        [0x050505, 0xF8F8F8, 0x121212, 0xE4E4E4, 0x333333, 0xCDCDCD, 0x6A6A6A, 0xB3B3B3], // contrast
        [0x23140D, 0x43251C, 0x7E472A, 0xA56436, 0xDA995D, 0xF7B872, 0xF8D392, 0xFFF2D0], // tungsten
        [], // neutral ramp
        [0xEF1515, 0xED7B18, 0xE6EF09, 0x1AEF47, 0x21DDEE, 0x1731ED, 0x9610EA, 0xF317BE]  // saturated
    ]
    static func make() -> CIImage {
        var bytes = Data(capacity: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let swatches = colors[y / 16]
            let value = swatches.isEmpty ? x * 0x010101 : swatches[x / 32]
            for shift in [16, 8, 0] { bytes.append(UInt8((value >> shift) & 255)) }
            bytes.append(255)
        }}
        return CIImage(bitmapData: bytes, bytesPerRow: width * 4, size: bounds.size, format: .RGBA8, colorSpace: Look.sRGB)
    }
}

@main private enum ImagingAudit {
    private static let ci = CIContext(options: [.useSoftwareRenderer: true,
        .workingColorSpace: Look.linear, .outputColorSpace: Look.sRGB, .cacheIntermediates: false])
    private static func rgb(_ image: CIImage) -> [UInt8] {
        precondition(image.extent == Chart.bounds, "a style changed framing")
        var bytes = [UInt8](repeating: 0, count: Chart.width * Chart.height * 4)
        ci.render(image, toBitmap: &bytes, rowBytes: Chart.width * 4, bounds: Chart.bounds,
                  format: .RGBA8, colorSpace: Look.sRGB)
        var result = [UInt8]()
        result.reserveCapacity(Chart.width * Chart.height * 3)
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            precondition(bytes[offset + 3] == 255, "style introduced transparent pixels")
            result.append(bytes[offset]); result.append(bytes[offset + 1]); result.append(bytes[offset + 2])
        }
        return result
    }
    private static func linear(_ image: CIImage) -> [Float] {
        var values = [Float](repeating: 0, count: Chart.width * Chart.height * 4)
        ci.render(image, toBitmap: &values, rowBytes: Chart.width * 16, bounds: Chart.bounds,
                  format: .RGBAf, colorSpace: Look.linear)
        precondition(values.allSatisfy(\.isFinite))
        return values
    }
    private static func delta(_ a: [UInt8], _ b: [UInt8], _ row: Int? = nil) -> Double {
        let count = a.count / 8
        let region = row.map { ($0 * count)..<(($0 + 1) * count) } ?? 0..<a.count
        var total = 0
        for i in region { total += abs(Int(a[i]) - Int(b[i])) }
        return Double(total) / Double(region.count)
    }
    private static func number(_ value: Double) -> String { String(format: "%.3f", value) }
    private static func levels(_ pixels: [UInt8]) -> (Int, Int, Int) {
        let start = pixels.count / 8 * 6
        var blacks = 0, whites = 0, levels = Set<Int>()
        for x in 0..<256 {
            var sum = 0
            for y in 0..<16 {
                let p = start + (y * 256 + x) * 3
                sum += Int(pixels[p]) * 21 + Int(pixels[p+1]) * 72 + Int(pixels[p+2]) * 7
            }
            let gray = (sum + 800) / 1600
            if gray < 2 { blacks += 1 } else if gray > 253 { whites += 1 }
            levels.insert(gray)
        }
        return (blacks, whites, levels.count)
    }
    static func main() throws {
        let image = Chart.make(), reference = rgb(image), raw = linear(image)
        precondition(Look.allCases.count == 50)
        precondition(levels(reference).2 == 256, "8-bit reference ramp did not round trip")
        var data = [[UInt8]](), errors = [Double](), previewMAE = [Double]()
        if let path = ProcessInfo.processInfo.environment["CHART_PATH"] {
            try ci.writePNGRepresentation(of: image, to: URL(fileURLWithPath: path),
                                        format: .RGBA8, colorSpace: Look.sRGB, options: [:])
        }
        for look in Look.allCases {
            autoreleasepool {
                func styled(_ amount: Double, preview: Bool = false) -> CIImage {
                    look.process(image, strength: amount, tone: 0, chroma: 0, preview: preview, seed: 42)
                }
                let zero = look.process(image, strength: 0, tone: 1, chroma: -1)
                precondition(rgb(zero) == reference, "zero must restore the source")
                let target = styled(1), result = rgb(target)
                let preview = delta(result, rgb(styled(1, preview: true)))
                precondition(preview <= 0.25, "full and preview paths diverged")
                previewMAE.append(preview)
                let a = linear(styled(0.5)), b = linear(target)
                var error = 0.0
                for i in raw.indices { error += abs(Double(a[i] - (raw[i] + b[i]) * 0.5)) }
                error /= Double(raw.count)
                precondition(error < 0.002, "mix is not continuous in linear light")
                errors.append(error)
                precondition((delta(reference, result) < 0.01) == (look == .natural), "identity mismatch")
                data.append(result)
            }
        }
        print("LOOK columns: index name nearest MAE identityMAE skinMAE grayBlack grayWhite grayLevels previewMAE mixMAE")
        for (i, output) in data.enumerated() {
            var other = -1, smallest = Double.infinity
            for j in data.indices where i != j {
                let distance = delta(output, data[j])
                if distance < smallest { smallest = distance; other = j }
            }
            let ramp = levels(output)
            print("LOOK", i, Look.allCases[i].rawValue, other, number(smallest), number(delta(reference, output)),
                  number(delta(reference, output, 0)), ramp.0, ramp.1, ramp.2, number(previewMAE[i]), number(errors[i]))
            precondition(smallest > 0.2, "duplicate output")
        }
        let encoded = try require(ci.pngRepresentation(of: image, format: .RGBA8, colorSpace: Look.sRGB, options: [:]))
        precondition(Recipe().render(encoded) == encoded, "unmodified original must not be transcoded")
        var recipe = Recipe()
        recipe.look = .stock21
        recipe.strength = 0.72; recipe.ev = -0.22
        recipe.fine.grade[band: 1].saturation = -0.26
        recipe.fine.grade[curve: 3].middle = 0.07
        recipe.fine.grade.shadowAmount = 0.28
        recipe.fine.clarity = 0.22; recipe.fine.radialEV = 0.5
        recipe.fine.reduction = 0.24; recipe.temperature = 5700
        recipe.fine.vibrance = 0.1; recipe.seed = 42
        let persisted = try JSONEncoder().encode(recipe)
        let restored = try JSONDecoder().decode(Recipe.self, from: persisted)
        precondition(restored == recipe)
        let preview = rgb(recipe.process(image))
        let jpeg = try require(recipe.render(encoded))
        let decoded = try require(CIImage(data: jpeg, options: [.applyOrientationProperty: true]))
        let deviation = delta(preview, rgb(decoded))
        precondition(deviation < 6, "JPEG output differs from preview")
        recipe.turns = 1; recipe.ratio = 1; recipe.fine.magnification = 2; recipe.fine.cropY = 1
        precondition(recipe.process(image).extent == CGRect(x: 0, y: 0, width: 64, height: 64))
        precondition(recipe.cropRect(CGRect(x: 0, y: 0, width: 128, height: 256)).minY == 0)
        print("Imaging tests passed: 50 looks × 8 chart strips; JPEG channel MAE", number(deviation))
    }

    private enum Failure: Error { case imageUnavailable }
    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw Failure.imageUnavailable }
        return value
    }
}
