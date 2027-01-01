import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

enum Look: String, CaseIterable, Codable {
    case natural = "原色", ccd = "CCD", film = "胶片", cool = "冷白", warm = "暖调", mono = "黑白", soft = "柔光", cinema = "电影", negative = "彩负", portrait = "自然人像", vintage = "褪色", street = "街拍"
    case stock1 = "琥珀100", stock2 = "暖金200", stock3 = "柔彩400", stock4 = "鲜彩100", stock5 = "日光200", stock6 = "暮色400", stock7 = "青影800", stock8 = "银盐100", stock9 = "银盐400", stock10 = "反转50", stock11 = "千禧蓝", stock12 = "千禧粉", stock13 = "闪光白", stock14 = "冷青数码", stock15 = "暖黄数码", stock16 = "低感数码", stock17 = "高感数码", stock18 = "旧日数码", stock19 = "奶油肤色", stock20 = "清透肤色", stock21 = "暖阳人像", stock22 = "冷调人像", stock23 = "柔雾人像", stock24 = "自然肤色", stock25 = "钨光500", stock26 = "蓝橙电影", stock27 = "低调电影", stock28 = "日光电影", stock29 = "夜幕电影", stock30 = "银幕黑白", stock31 = "复古银幕", stock32 = "暮光电影", stock33 = "森林", stock34 = "海岸", stock35 = "雪原", stock36 = "沙漠", stock37 = "晨光", stock38 = "晚霞"
    var stockBase: Look? {
        switch self {
        case .stock1, .stock2, .stock3, .stock4, .stock5, .stock6, .stock7, .stock8, .stock9, .stock10: return .film
        case .stock11, .stock12, .stock13, .stock14, .stock15, .stock16, .stock17, .stock18: return .ccd
        case .stock19, .stock20, .stock21, .stock22, .stock23, .stock24: return .portrait
        case .stock25, .stock26, .stock27, .stock28, .stock29, .stock30, .stock31, .stock32: return .cinema
        case .stock33, .stock34, .stock35, .stock36, .stock37, .stock38: return .natural
        default: return nil
        }
    }
    var stockIndex: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    var category: String {
        switch self {
        case .stock1, .stock2, .stock3, .stock4, .stock5, .stock6, .stock7, .stock8, .stock9, .stock10: return "胶片"
        case .stock11, .stock12, .stock13, .stock14, .stock15, .stock16, .stock17, .stock18: return "数码"
        case .stock19, .stock20, .stock21, .stock22, .stock23, .stock24: return "人像"
        case .stock25, .stock26, .stock27, .stock28, .stock29, .stock30, .stock31, .stock32: return "电影"
        case .stock33, .stock34, .stock35, .stock36, .stock37, .stock38: return "风景"
        case .film, .negative, .vintage, .mono: return "胶片"
        case .natural, .ccd, .cool, .warm: return "数码"
        case .portrait, .soft: return "人像"
        case .cinema, .street: return "电影"
        }
    }
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    static func makeContext() -> CIContext {
        CIContext(options: [.workingColorSpace: linear, .outputColorSpace: sRGB, .cacheIntermediates: false])
    }
    static let context = makeContext()
    func process(_ raw: CIImage, strength: Double, tone: Double, chroma: Double, preview: Bool = false, seed: UInt32 = 0) -> CIImage {
        let a = strength.isFinite ? min(max(strength, 0), 1) : 0
        guard a > 0 else { return raw }
        let t = tone.isFinite ? min(max(tone, -1), 1) : 0
        let c = chroma.isFinite ? min(max(chroma, -1), 1) : 0
        let graded = fullLook(raw, strength: 1, tone: t, chroma: c, preview: preview, seed: seed)
        let target = IndependentColorResponse.apply(graded, look: self)
        guard a < 1 else { return target }
        let blend = CIFilter.dissolveTransition()
        blend.inputImage = raw
        blend.targetImage = target
        blend.time = Float(a)
        return (blend.outputImage ?? raw).cropped(to: raw.extent)
    }
    private static func adjustPalette(_ image: CIImage, tone: Double, chroma: Double) -> CIImage {
        guard tone != 0 || chroma != 0 else { return image }
        let color = CIFilter.colorControls()
        color.inputImage = image
        color.saturation = Float(1 + chroma * 0.45)
        let curve = CIFilter.toneCurve()
        curve.inputImage = color.outputImage ?? image
        let shift = CGFloat(tone) * 0.15
        curve.point0 = CGPoint(x: 0, y: 0)
        curve.point1 = CGPoint(x: 0.25, y: 0.25 + shift)
        curve.point2 = CGPoint(x: 0.5, y: 0.5 + shift)
        curve.point3 = CGPoint(x: 0.75, y: 0.75 + shift * 0.6)
        curve.point4 = CGPoint(x: 1, y: 1)
        return (curve.outputImage ?? image).cropped(to: image.extent)
    }
    private func fullLook(_ raw: CIImage, strength: Double, tone: Double, chroma: Double, preview: Bool, seed: UInt32) -> CIImage {
        guard strength > 0, self != .natural || tone != 0 || chroma != 0 else { return raw }
        if let base = stockBase {
            let profiles: [(Float, Float, Float, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.92, 0.94, 0.01, 450, 3, 0.03, 0.02),
                (1.08, 1.04, 0.01, -650, 4, 0.015, 0.04),
                (0.88, 0.87, 0.02, -180, 2, 0.05, 0.06),
                (1.24, 1.14, 0, 100, -2, 0.005, 0.025),
                (1.02, 1.01, 0, 250, 0, 0.02, 0.03),
                (0.84, 1.08, -0.02, -450, 5, 0.03, 0.08),
                (0.77, 1.12, -0.025, 800, -7, 0.025, 0.09),
                (0, 1.12, 0, 0, 0, 0.01, 0.02),
                (0, 1.25, -0.01, 0, 0, 0.035, 0.04),
                (1.3, 1.22, -0.01, 150, -3, 0, 0.01),
                (0.91, 1.16, 0, 950, -6, 0.005, 0.01),
                (0.88, 1.06, 0.015, -350, 12, 0.01, 0.025),
                (0.78, 1.25, 0.035, 100, 0, 0, 0.005),
                (0.95, 1.13, -0.01, 700, -14, 0.01, 0.01),
                (1.12, 1.1, 0.01, -850, 3, 0.005, 0.02),
                (1.03, 1.18, 0, 0, 0, 0, 0.01),
                (0.72, 1.26, -0.035, 450, 5, 0.025, 0.04),
                (0.81, 0.93, 0.02, -200, 7, 0.045, 0.03),
                (0.83, 0.85, 0.025, -450, 4, 0.045, 0.055),
                (0.92, 0.92, 0.035, 400, 2, 0.025, 0.045),
                (1.04, 0.94, 0.015, -700, 3, 0.025, 0.03),
                (0.87, 0.96, 0.015, 650, 4, 0.02, 0.04),
                (0.75, 0.82, 0.025, 150, 5, 0.06, 0.07),
                (1, 0.98, 0, 0, 0, 0.01, 0.02),
                (0.82, 1.08, -0.015, 1050, -4, 0.025, 0.07),
                (0.91, 1.16, -0.01, 500, -8, 0.015, 0.04),
                (0.69, 1.24, -0.045, 100, 2, 0.015, 0.035),
                (0.95, 1.03, 0.005, -250, 0, 0.025, 0.05),
                (0.78, 1.18, -0.035, 850, 6, 0.025, 0.06),
                (0, 1.28, -0.015, 0, 0, 0.025, 0.03),
                (0.76, 0.89, 0.015, -400, 5, 0.065, 0.055),
                (0.94, 1.1, -0.02, -650, 8, 0.03, 0.06),
                (1.18, 1.07, -0.01, 150, -12, 0.005, 0.02),
                (1.15, 1.04, 0.015, 650, -5, 0.01, 0.035),
                (0.75, 1.01, 0.04, 450, 0, 0.01, 0.055),
                (1.14, 1.13, 0.005, -850, 4, 0.005, 0.025),
                (1.05, 0.94, 0.02, -400, 2, 0.025, 0.05),
                (1.22, 1.08, -0.01, -950, 10, 0.02, 0.045)
            ]
            let index = stockIndex - 12
            guard profiles.indices.contains(index) else { return raw }
            let p = profiles[index]
            let a = Float(min(max(strength,0),1))
            let result = base.fullLook(raw, strength: 1, tone: 0, chroma: 0, preview: preview, seed: seed)
            let grade = CIFilter.colorControls()
            grade.inputImage = result
            grade.saturation = 1 + (p.0 - 1) * a
            grade.contrast = 1 + (p.1 - 1) * a
            grade.brightness = p.2 * a
            let balance = CIFilter.temperatureAndTint()
            balance.inputImage = grade.outputImage ?? result
            balance.neutral = CIVector(x:6500,y:0)
            balance.targetNeutral = CIVector(x:6500 + p.3*CGFloat(a),y:p.4*CGFloat(a))
            let curve = CIFilter.toneCurve()
            curve.inputImage = balance.outputImage ?? result
            curve.point0 = CGPoint(x:0,y:p.5*CGFloat(a))
            curve.point1 = CGPoint(x:0.25,y:0.25+p.5*CGFloat(a)*0.5)
            curve.point2 = CGPoint(x:0.5,y:0.5)
            curve.point3 = CGPoint(x:0.75,y:0.75-p.6*CGFloat(a)*0.4)
            curve.point4 = CGPoint(x:1,y:1-p.6*CGFloat(a))
            return Self.adjustPalette((curve.outputImage ?? result).cropped(to: raw.extent), tone: tone, chroma: chroma)
        }
        let extent = raw.extent
        let amount = Float(min(max(strength, 0), 1))
        let color = CIFilter.colorControls()
        color.inputImage = raw
        let saturation: Float = self == .natural ? 1 : self == .mono ? 0 : self == .ccd ? 1.08 : self == .film ? 0.86 : 0.96
        color.saturation = max(0, 1 + (saturation - 1 + Float(chroma) * 0.45) * amount)
        color.contrast = 1 + (self == .natural ? 0 : self == .ccd ? 0.18 : -0.07) * amount
        color.brightness = (self == .natural ? 0 : 0.015) * amount
        var result = color.outputImage ?? raw
        let curve = CIFilter.toneCurve()
        curve.inputImage = result
        let shift = CGFloat(tone) * CGFloat(amount) * 0.15
        curve.point0 = CGPoint(x: 0, y: 0)
        curve.point1 = CGPoint(x: 0.25, y: 0.25 + shift)
        curve.point2 = CGPoint(x: 0.5, y: 0.5 + shift)
        curve.point3 = CGPoint(x: 0.75, y: 0.75 + shift * 0.6)
        curve.point4 = CGPoint(x: 1, y: 1)
        result = curve.outputImage ?? result
        if self == .cool || self == .warm || self == .ccd || self == .film {
            let temp = CIFilter.temperatureAndTint()
            temp.inputImage = result
            temp.neutral = CIVector(x: 6500, y: 0)
            temp.targetNeutral = CIVector(x: 6500 + CGFloat(amount) * (self == .cool || self == .ccd ? 900 : -900), y: 0)
            result = temp.outputImage ?? result
        }
        if self == .film || self == .negative {
            // Display-referred approximation; not a measured negative-to-scan transform.
            result = FilmResponse.apply(result, vivid: self == .negative, amount: amount)
            result = FilmResponse.optical(result, amount: amount, vivid: self == .negative)
        }
        if self == .ccd {
            let response = CIFilter.toneCurve()
            response.inputImage = result
            let a = CGFloat(amount)
            response.point0 = CGPoint(x: 0, y: 0.005 * a)
            response.point1 = CGPoint(x: 0.25, y: 0.25 - 0.035 * a)
            response.point2 = CGPoint(x: 0.5, y: 0.5 + 0.015 * a)
            response.point3 = CGPoint(x: 0.75, y: 0.75 + 0.045 * a)
            response.point4 = CGPoint(x: 1, y: 1 - 0.005 * a)
            result = response.outputImage ?? result
        }
        if self == .portrait || self == .soft {
            let smooth = result.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.015 * amount, "inputSharpness": 0.55])
            let skin = result.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 1.8, y: -0.7, z: -1.1, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ]).applyingFilter("CIColorClamp")
            let masked = smooth.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: skin])
            result = masked.cropped(to: extent)
        }
        if self == .soft {
            let bloom = CIFilter.bloom()
            bloom.inputImage = result.clampedToExtent()
            bloom.radius = Float(max(extent.width, extent.height) / 250)
            bloom.intensity = 0.22 * amount
            result = (bloom.outputImage ?? result).cropped(to: extent)
        }
        if self == .ccd || self == .film {
            let vignette = CIFilter.vignette()
            vignette.inputImage = result
            vignette.intensity = 0.45 * amount
            vignette.radius = 1.2
            result = vignette.outputImage ?? result
            result = Emulsion.texture(result, digital: self == .ccd, amount: CGFloat(amount), seed: seed)
        }
        if [.cinema, .negative, .portrait, .vintage, .street].contains(self) {
            let grade = CIFilter.colorControls()
            grade.inputImage = result
            grade.saturation = 1 + (self == .negative ? 0.16 : self == .street ? -0.28 : self == .portrait ? -0.04 : -0.16) * amount
            grade.contrast = 1 + (self == .street ? 0.24 : self == .vintage ? -0.18 : self == .cinema ? 0.10 : 0.03) * amount
            grade.brightness = (self == .vintage ? 0.035 : 0) * amount
            result = grade.outputImage ?? result
            let curve = CIFilter.toneCurve()
            curve.inputImage = result
            let a = CGFloat(amount)
            curve.point0 = CGPoint(x: 0, y: (self == .vintage ? 0.10 : self == .cinema ? 0.035 : 0.015) * a)
            curve.point1 = CGPoint(x: 0.25, y: 0.25 + (self == .street ? -0.045 : 0.025) * a)
            curve.point2 = CGPoint(x: 0.5, y: 0.5)
            curve.point3 = CGPoint(x: 0.75, y: 0.75 + (self == .negative ? 0.045 : -0.025) * a)
            curve.point4 = CGPoint(x: 1, y: 1 - 0.025 * a)
            result = curve.outputImage ?? result
            if self == .cinema || self == .negative {
                let balance = CIFilter.temperatureAndTint()
                balance.inputImage = result
                balance.neutral = CIVector(x: 6500, y: 0)
                balance.targetNeutral = CIVector(x: 6500 + (self == .cinema ? 450 : -350) * a, y: 4 * a)
                result = balance.outputImage ?? result
            }
        }
        return result.cropped(to: extent)
    }
}

// Authored style simulations, not measured film or sensor calibration.
// Per-look channel response: y = x + k*x*(1-x), with fixed black/white endpoints.
// Monochrome and neutral looks intentionally retain equal channel response.
private enum IndependentColorResponse {
    private static let profiles: [(CGFloat, CGFloat, CGFloat)] = [
        (0.000, 0.000, 0.000),
        (0.040, -0.020, -0.080),
        (-0.050, 0.030, 0.080),
        (-0.080, 0.000, 0.100),
        (0.100, 0.020, -0.090),
        (0.000, 0.000, 0.000),
        (0.025, 0.015, -0.015),
        (-0.080, 0.020, 0.060),
        (0.090, -0.040, -0.030),
        (0.040, 0.015, -0.035),
        (-0.030, 0.040, 0.070),
        (0.060, -0.030, -0.060),
        (0.140, 0.040, -0.120),
        (0.190, 0.080, -0.160),
        (0.050, -0.020, 0.025),
        (0.110, -0.070, 0.040),
        (0.025, 0.060, -0.045),
        (-0.040, -0.070, 0.130),
        (-0.120, 0.080, 0.160),
        (0.000, 0.000, 0.000),
        (0.000, 0.000, 0.000),
        (0.140, -0.120, 0.090),
        (-0.120, -0.025, 0.180),
        (0.120, -0.100, 0.090),
        (0.025, 0.015, 0.040),
        (-0.100, 0.120, 0.080),
        (0.160, 0.055, -0.170),
        (0.015, -0.035, 0.025),
        (-0.070, 0.060, 0.130),
        (0.090, -0.045, -0.080),
        (0.085, 0.045, -0.040),
        (0.035, 0.025, 0.060),
        (0.150, 0.055, -0.090),
        (-0.035, 0.015, 0.105),
        (0.055, 0.035, 0.025),
        (0.015, 0.005, -0.010),
        (-0.130, 0.035, 0.190),
        (0.130, -0.060, 0.150),
        (-0.080, -0.035, 0.055),
        (0.055, 0.015, -0.045),
        (-0.100, -0.045, 0.170),
        (0.000, 0.000, 0.000),
        (0.130, 0.055, -0.110),
        (0.090, -0.065, 0.130),
        (-0.080, 0.170, -0.040),
        (-0.090, 0.080, 0.160),
        (-0.035, 0.035, 0.100),
        (0.180, 0.060, -0.140),
        (0.100, 0.045, 0.015),
        (0.200, -0.045, -0.120)
    ]
    static func apply(_ image: CIImage, look: Look) -> CIImage {
        let i = look.stockIndex
        guard profiles.indices.contains(i) else { return image }
        let p = profiles[i]
        guard p.0 != 0 || p.1 != 0 || p.2 != 0 else { return image }
        func coefficients(_ k: CGFloat) -> CIVector {
            CIVector(x: 0, y: 1 + k, z: -k, w: 0)
        }
        // Extended-range behavior requires separate HDR output validation.
        return image.applyingFilter("CIColorPolynomial", parameters: [
            "inputRedCoefficients": coefficients(p.0),
            "inputGreenCoefficients": coefficients(p.1),
            "inputBlueCoefficients": coefficients(p.2)
        ]).cropped(to: image.extent)
    }
}

// Authored negative response. The density model and cross-channel mix are not
// calibration data for a named stock. Cache the 33³ SDR cube per endpoint.
enum FilmResponse {
    private static let gentle = cube(vivid: false)
    private static let vivid = cube(vivid: true)
    private static func cube(vivid: Bool) -> Data {
        let n = 33
        var values = [Float]()
        values.reserveCapacity(n*n*n*4)
        // Relative density limits shape the toe and roll-off in this creative look.
        let base: [Float] = [0.22, 0.65, 0.85]
        let maximum: [Float] = [2.00, 2.45, 3.05]
        func density(_ exposure: Float, _ channel: Int) -> Float {
            let toe: Float = vivid ? -3.05 : -3.35
            let shoulder: Float = vivid ? 0.40 : 0.65
            func sp(_ x: Float) -> Float { log1p(exp(min(x, 30))) }
            func shape(_ x: Float) -> Float { (sp((x-toe)*4)-sp((x-shoulder)*4))/4 }
            let t = max(0, min(1, (shape(exposure)-shape(-3.4))/max(0.001,shape(0.55)-shape(-3.4))))
            return base[channel]+(maximum[channel]-base[channel])*t
        }
        func scan(_ x: Float, _ c: Int) -> Float {
            let h = log10(max(x,0.00001)/0.18)-1.44
            let d = density(h,c)-base[c]
            let black = density(-6,c)-base[c]
            let white = density(log10(1/0.18)-1.44,c)-base[c]
            // Beer-Lambert transmittance followed by provisional scanner inversion.
            let t = pow(10,-d), tb = pow(10,-black), tw = pow(10,-white)
            let normalized = max(0,min(1,(tb-t)/max(0.0001,tb-tw)))
            // Preserve scene midtones; the provisional scanner curve otherwise lifts them excessively.
            return min(1, max(0, x * 0.80 + normalized * 0.20))
        }
        // Factor the separable response into 99 evaluations instead of recomputing it
        // for each channel of every node. Rows of the dye mix sum to one.
        let curves: [[Float]] = (0..<3).map { channel in
            (0..<n).map { scan(Float($0) / Float(n - 1), channel) }
        }
        let cross: Float = vivid ? 0.018 : 0.032
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let red = curves[0][r], green = curves[1][g], blue = curves[2][b]
            values.append(red * (1 - cross) + green * cross)
            values.append(green * (1 - cross) + (red + blue) * 0.5 * cross)
            values.append(blue * (1 - cross) + green * cross)
            values.append(1)
        }}}
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    static func apply(_ image: CIImage, vivid isVivid: Bool, amount: Float) -> CIImage {
        let filter = CIFilter.colorCube()
        filter.inputImage = image
        filter.cubeDimension = 33
        filter.cubeData = isVivid ? vivid : gentle
        guard let mapped = filter.outputImage else { return image }
        let weighted = mapped.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount))])
        return weighted.composited(over: image).cropped(to: image.extent)
    }
    static func optical(_ image: CIImage, amount: Float, vivid: Bool) -> CIImage {
        let e = image.extent
        let scale = max(e.width,e.height)/3000
        // Highlight-only diffusion, deliberately subtle for backed negative stock.
        let highlights = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.9,y: 0,z: 0,w: 0),
            "inputGVector": CIVector(x: 0,y: 0.3,z: 0,w: 0),
            "inputBVector": CIVector(x: 0,y: 0,z: 0.12,w: 0),
            "inputBiasVector": CIVector(x: -0.65,y: -0.22,z: -0.09,w: 0)
        ]).applyingFilter("CIColorClamp").clampedToExtent()
        let glow = highlights.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1,8*scale)]).cropped(to:e)
        let subtle = glow.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x:0,y:0,z:0,w:CGFloat(amount)*0.13)])
        return subtle.applyingFilter("CIScreenBlendMode",parameters:[kCIInputBackgroundImageKey:image]).cropped(to:e)
    }
}
