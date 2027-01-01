import AVKit
import PencilKit
import PhotosUI
import CoreLocation
import ImageIO
import MapKit
import SwiftUI
import AVFoundation
import Photos
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import CoreMotion

@main struct FinneraApp: App {
    var body: some Scene { WindowGroup { CameraScreen() } }
}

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
    static let context = CIContext()
    func process(_ raw: CIImage, strength: Double, tone: Double, chroma: Double, preview: Bool = false) -> CIImage {
        let a = strength.isFinite ? min(max(strength, 0), 1) : 0
        guard a > 0 else { return raw }
        let t = tone.isFinite ? min(max(tone, -1), 1) : 0
        let c = chroma.isFinite ? min(max(chroma, -1), 1) : 0
        let graded = fullLook(raw, strength: 1, tone: t, chroma: c, preview: preview)
        let target = IndependentColorResponse.apply(graded, look: self)
        guard a < 1 else { return target }
        let mask = CIImage(color: CIColor(red: CGFloat(a), green: CGFloat(a), blue: CGFloat(a), alpha: 1)).cropped(to: raw.extent)
        return target.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: raw, kCIInputMaskImageKey: mask
        ]).cropped(to: raw.extent)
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
    private func fullLook(_ raw: CIImage, strength: Double, tone: Double, chroma: Double, preview: Bool) -> CIImage {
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
            let result = base.fullLook(raw, strength: 1, tone: 0, chroma: 0, preview: preview)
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
            result = Emulsion.texture(result, digital: self == .ccd, amount: CGFloat(amount))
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

// Independent RGB response, cached 33^3 cube. The density endpoints are
// approximate readings of Kodak E-4046A; the display mapping is provisional.
enum FilmResponse {
    private static let gentle = cube(vivid: false)
    private static let vivid = cube(vivid: true)
    private static func cube(vivid: Bool) -> Data {
        let n = 33
        var values = [Float]()
        values.reserveCapacity(n*n*n*4)
        // E-4050 approximate graph endpoints; interior shape and scan transform are modeled.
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
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let rf = Float(r)/Float(n-1), gf = Float(g)/Float(n-1), bf = Float(b)/Float(n-1)
            values += [scan(rf,0),scan(gf,1),scan(bf,2),1]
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

final class CaptureLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    override init() { super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyHundredMeters }
    func enable(_ enabled: Bool) {
        if !enabled { manager.stopUpdatingLocation(); return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways { manager.startUpdatingLocation() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if UserDefaults.standard.bool(forKey:"finnera.location.enabled") { enable(true) }
    }
    var current: CLLocation? {
        guard UserDefaults.standard.bool(forKey:"finnera.location.enabled"), let l = manager.location, abs(l.timestamp.timeIntervalSinceNow) < 60, l.horizontalAccuracy >= 0 else { return nil }
        return l
    }
}
final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate {
    weak var previewView: PreviewView?
    let session = AVCaptureSession()
    let captureLocation = CaptureLocation()
    @Published private(set) var shotDate = Date()
    @Published private(set) var shotLocation: CLLocation?
    var shotProperties: [String:Any] { guard let data = original ?? photo, let source = CGImageSourceCreateWithData(data as CFData,nil) else { return [:] }; return CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] ?? [:] }
    func removeShotLocation() {
        shotLocation = nil
        if unsaved, let data = photo { do { try persistDraft(data,original:original) } catch { message = error.localizedDescription } }
    }
    var shotModel: String { (shotProperties[kCGImagePropertyTIFFDictionary as String] as? [String:Any])?[kCGImagePropertyTIFFModel as String] as? String ?? UIDevice.current.model }
    private let queue = DispatchQueue(label: "finnera.capture")
    private let output = AVCapturePhotoOutput()
    @Published var liveEnabled = false
    @Published private(set) var liveAvailable = false
    @Published var stack = CaptureStack.single
    @Published private(set) var canBracket = false
    private var activeStack = CaptureStack.single
    private var frames: [ExposureFrame] = []
    private var liveCapture = false
    private var pairedDraft = false
    private var liveStill: Data?
    private var liveMovie: URL?
    private static var liveURL: URL { draftURL.deletingLastPathComponent().appendingPathComponent("FinneraLive.mov") }
    private func refreshLiveSupport() {
        let brackets = output.maxBracketedCapturePhotoCount >= 3 && output.availablePhotoCodecTypes.contains(.jpeg)
        DispatchQueue.main.async { self.canBracket = brackets; if !brackets { self.stack = .single } }
        let supported = output.isLivePhotoCaptureSupported && session.sessionPreset == .photo
        if supported && !output.isLivePhotoCaptureEnabled { output.isLivePhotoCaptureEnabled = true }
        DispatchQueue.main.async { self.liveAvailable = supported; if !supported { self.liveEnabled = false } }
    }
    private let movieOutput = AVCaptureMovieFileOutput()
    @Published private(set) var recording = false
    @Published private(set) var movieAvailable = false
    @Published private(set) var videoPresets: [String] = []
    @Published var videoQuality = "1080p"
    @Published private(set) var frameRates: [Int32] = []
    @Published private(set) var frameRate: Int32 = 0
    private func readFrameRates(_ device: AVCaptureDevice) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        let rates = [Int32(24), 25, 30, 50, 60].filter { fps in
            ranges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
        }
        let fixed = device.activeVideoMinFrameDuration == device.activeVideoMaxFrameDuration
        let current = rates.first { CMTime(value: 1, timescale: $0) == device.activeVideoMinFrameDuration }
        DispatchQueue.main.async { self.frameRates = rates; self.frameRate = fixed ? (current ?? 0) : 0 }
    }
    func setFrameRate(_ rate: Int32) {
        guard !busy, !recording, !switching else { return }
        adjustDevice { d in
            if rate == 0 {
                d.activeVideoMinFrameDuration = .invalid
                d.activeVideoMaxFrameDuration = .invalid
            } else {
                let duration = CMTime(value: 1, timescale: rate)
                guard d.activeFormat.videoSupportedFrameRateRanges.contains(where: {
                    $0.minFrameDuration <= duration && duration <= $0.maxFrameDuration
                }) else {
                    DispatchQueue.main.async { self.message = "当前格式不支持该帧率" }
                    return
                }
                d.activeVideoMinFrameDuration = duration
                d.activeVideoMaxFrameDuration = duration
            }
            self.readFrameRates(d)
        }
    }
    private func refreshVideoPresets() {
        let choices: [(String, AVCaptureSession.Preset)] = [("720p", .hd1280x720), ("1080p", .hd1920x1080), ("4K", .hd4K3840x2160)]
        let available = choices.filter { session.canSetSessionPreset($0.1) }.map { $0.0 }
        DispatchQueue.main.async { self.videoPresets = available; if !available.contains(self.videoQuality) { self.videoQuality = available.last ?? "1080p" } }
    }
    func setVideoMode(_ enabled: Bool, quality: String) {
        queue.async {
            guard !self.movieOutput.isRecording else { return }
            let preset: AVCaptureSession.Preset = !enabled ? .photo : quality == "4K" ? .hd4K3840x2160 : quality == "720p" ? .hd1280x720 : .hd1920x1080
            guard self.session.canSetSessionPreset(preset) else { DispatchQueue.main.async { self.message = "当前镜头不支持所选分辨率" }; return }
            self.session.beginConfiguration()
            if enabled && self.output.isLivePhotoCaptureEnabled { self.output.isLivePhotoCaptureEnabled = false }
            self.session.sessionPreset = preset
            if #available(iOS 16, *), self.session.outputs.contains(self.videoOutput) {
                self.videoOutput.automaticallyConfiguresOutputBufferDimensions = !enabled
                if enabled { self.videoOutput.deliversPreviewSizedOutputBuffers = false }
            }
            self.session.commitConfiguration()
            self.refreshLiveSupport()
            if enabled { DispatchQueue.main.async { self.videoQuality = quality } }
            if let c = self.videoOutput.connection(with: .video) ?? self.movieOutput.connection(with: .video), c.isVideoStabilizationSupported {
                c.preferredVideoStabilizationMode = enabled ? .auto : .off
            }
            if let d = self.input?.device { self.configurePro(d); self.configureZoom(d, reset: false) }
        }
    }
    @Published private(set) var pendingMovie: URL?
    private var audioInput: AVCaptureDeviceInput?
    private let micOutput = AVCaptureAudioDataOutput()
    private var recorder: MovieRecorder?
    @Published var hevc = false
    @Published private(set) var dataVideo = false
    @Published private(set) var paused = false
    @Published private(set) var movieSeconds = 0
    func pauseMovie() {
        guard recording, !busy else { return }
        paused.toggle()
        let value = paused
        previewQueue.async { self.recorder?.paused = value }
    }
    private func finishStream(_ reason: String? = nil) {
        guard let recorder else { return }
        self.recorder = nil
        DispatchQueue.main.async { self.busy = true }
        recorder.finish { error in
            DispatchQueue.main.async {
                self.recording = false
                self.busy = false
                self.paused = false
                if let error {
                    try? FileManager.default.removeItem(at: Self.movieDraftURL)
                    self.message = reason ?? error.localizedDescription
                } else {
                    self.pendingMovie = Self.movieDraftURL
                    self.message = reason ?? "录像完成，请保存"
                }
            }
        }
    }
    private func stopStream() {
        previewQueue.async { self.finishStream("录像中断，请检查已录制片段") }
    }
    func toggleRecording() {
        guard ready, !busy, !switching, movieAvailable else { message = "相机正在准备或当前模式不支持录像"; return }
        if recording {
            busy = true
            if dataVideo { previewQueue.async { self.finishStream() } }
            else { queue.async { if self.movieOutput.isRecording { self.movieOutput.stopRecording() } } }
            return
        }
        guard ProcessInfo.processInfo.thermalState != .critical else { message = "设备过热，冷却后再录像"; return }
        let useHEVC = hevc, useStream = dataVideo
        guard pendingMovie == nil else { message = "请先保存上一段录像"; return }
        busy = true
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            self.queue.async {
                guard self.wantsRunning, self.session.isRunning else { DispatchQueue.main.async { self.busy = false }; return }
                if allowed && self.audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: microphone) {
                    self.session.beginConfiguration()
                    if self.session.canAddInput(input) { self.session.addInput(input); self.audioInput = input }
                    self.session.commitConfiguration()
                }
                let url = Self.movieDraftURL
                do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { DispatchQueue.main.async { self.busy = false; self.message = error.localizedDescription }; return }
                guard !FileManager.default.fileExists(atPath: url.path) else { DispatchQueue.main.async { self.pendingMovie = url; self.busy = false; self.message = "请先处理上一段录像" }; return }
                if useStream {
                    guard self.videoOutput.connection(with: .video)?.isActive == true else {
                        DispatchQueue.main.async { self.busy = false; self.message = "视频数据连接不可用" }
                        return
                    }
                    if allowed && self.audioInput != nil && !self.session.outputs.contains(self.micOutput) {
                        self.session.beginConfiguration()
                        if self.session.canAddOutput(self.micOutput) {
                            self.session.addOutput(self.micOutput)
                            self.micOutput.setSampleBufferDelegate(self, queue: self.previewQueue)
                        }
                        self.session.commitConfiguration()
                    }
                    let sound = allowed && self.micOutput.connection(with: .audio)?.isActive == true
                    self.previewQueue.async {
                        do {
                            self.recorder = try MovieRecorder(url: url, hevc: useHEVC, sound: sound)
                            DispatchQueue.main.async {
                                self.movieSeconds = 0; self.recording = true; self.busy = false
                                self.message = sound ? "" : "麦克风不可用，正在静音录像"
                            }
                        } catch { DispatchQueue.main.async { self.busy = false; self.message = error.localizedDescription } }
                    }
                    return
                }
                guard let connection = self.movieOutput.connection(with: .video), connection.isActive else { DispatchQueue.main.async { self.busy = false; self.message = "录像连接不可用" }; return }
                if #available(iOS 17.0, *), connection.isVideoRotationAngleSupported(self.captureAngle) { connection.videoRotationAngle = self.captureAngle }
                else if connection.isVideoOrientationSupported { connection.videoOrientation = self.legacyOrientation }
                self.movieOutput.startRecording(to: url, recordingDelegate: self)
            }
        }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.recording = true; self.busy = false }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let successful = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
        DispatchQueue.main.async { self.recording = false; self.busy = false; if successful { self.pendingMovie = outputFileURL; self.message = "录像完成，请保存" } else { try? FileManager.default.removeItem(at: outputFileURL); self.message = error?.localizedDescription ?? "录像失败" } }
    }
    func acceptDualPhoto(_ data: Data) {
        guard !unsaved else { message = "请先处理上一张照片"; return }
        shotDate = Date(); shotLocation = captureLocation.current
        fused = nil; recipe = Recipe(); photo = data; original = data; unsaved = true
        showDevelopment(data, ratio: nil)
        do { try persistDraft(data, original: data) } catch { message = error.localizedDescription }
    }
    func acceptDualMovie(_ url: URL) {
        guard pendingMovie == nil else { message = "请先保存上一段录像"; return }
        do { try FileManager.default.createDirectory(at: Self.movieDraftURL.deletingLastPathComponent(), withIntermediateDirectories: true); try FileManager.default.moveItem(at: url, to: Self.movieDraftURL); pendingMovie = Self.movieDraftURL; message = "双摄录像完成" } catch { pendingMovie = url; message = error.localizedDescription }
    }
    func discardMovie() {
        guard !busy, !recording, let url = pendingMovie else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            pendingMovie = nil
            message = ""
        } catch { message = error.localizedDescription }
    }
    func saveMovie() {
        guard let url = pendingMovie, !busy, !recording else { return }
        busy = true
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { DispatchQueue.main.async { self.busy = false; self.message = "请允许添加照片" }; return }
            PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil) } completionHandler: { success, error in
                DispatchQueue.main.async { self.busy = false; if success { do { try FileManager.default.removeItem(at: url); self.pendingMovie = nil; self.message = "录像已保存" } catch { self.message = "录像已保存，但草稿清理失败" } } else { self.message = error?.localizedDescription ?? "录像保存失败" } }
            }
        }
    }
    private let videoOutput = AVCaptureVideoDataOutput()
    private let previewQueue = DispatchQueue(label: "finnera.live-filter", qos: .userInitiated)
    private let previewContext = CIContext(options: [.cacheIntermediates: false])
    @Published var portrait = PortraitSettings()
    private let portraitRenderer = PortraitRenderer()
    @Published var monitoring = Monitoring()
    private var aids = Monitoring()
    @Published private(set) var subjectFrame: CGImage?
    private var subjectActive = false
    private var subjectGeneration = 0
    private var streamGeneration = 0
    func setSubjectPreview(_ enabled: Bool) {
        subjectGeneration += 1
        let generation = subjectGeneration
        subjectFrame = nil
        previewQueue.async { self.subjectActive = enabled; self.streamGeneration = generation }
    }
    private var previewPortrait = PortraitSettings()
    private var revision = 0
    private var activeRevision = 0
    private var previewLook: Look = .natural
    private var previewStrength = 1.0, previewTone = 0.0, previewChroma = 0.0
    private var lastPreviewTime = 0.0
    private let previewDelivery = DispatchSemaphore(value: 1)
    @Published private(set) var filteredFrame: CGImage?
    @Published private(set) var histogram: [CGFloat] = []
    private var histogramEnabled = false
    private var lastHistogramTime = 0.0
    func setHistogramEnabled(_ enabled: Bool) { previewQueue.async { self.histogramEnabled = enabled } }
    private func calculateHistogram(_ image: CIImage) -> [CGFloat]? {
        let e = image.extent
        guard !e.isEmpty, !e.isInfinite, e.width.isFinite, e.height.isFinite else { return nil }
        let small = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: 64 / e.width, y: 64 / e.height))
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress { previewContext.render(small, toBitmap: base, rowBytes: 64 * 4, bounds: CGRect(x: 0, y: 0, width: 64, height: 64), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) }
        }
        var bins = [CGFloat](repeating: 0, count: 32)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let luma = 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i+1]) + 0.0722 * Double(pixels[i+2])
            bins[min(31, Int(luma) / 8)] += 1
        }
        let peak = max(1, bins.max() ?? 1)
        return bins.map { $0 / peak }
    }
    func updateLiveLook(_ look: Look, strength: Double, tone: Double, chroma: Double) {
        let settings = liveEnabled ? PortraitSettings() : portrait
        let assists = monitoring
        revision += 1
        let next = revision
        if !assists.enabled && !settings.enabled && (!strength.isFinite || strength <= 0 || (look == .natural && tone == 0 && chroma == 0)) { filteredFrame = nil }
        previewQueue.async { self.activeRevision = next; self.aids = assists; self.previewPortrait = settings; self.previewLook = look; self.previewStrength = strength; self.previewTone = tone; self.previewChroma = chroma }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === micOutput {
            do { try recorder?.appendAudio(sampleBuffer) } catch { finishStream(error.localizedDescription) }
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let raw = CIImage(cvPixelBuffer: buffer)
        var recorded: CIImage?
        if let recorder, !recorder.paused {
            let image = previewLook.process(portraitRenderer.render(raw, settings: previewPortrait, live: true), strength: previewStrength, tone: previewTone, chroma: previewChroma)
            do {
                let previous = Int(recorder.elapsed)
                recorded = try recorder.append(image, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), context: previewContext)
                let seconds = Int(recorder.elapsed)
                if seconds != previous { DispatchQueue.main.async { self.movieSeconds = seconds } }
            } catch { finishStream(error.localizedDescription) }
        }
        let now = CACurrentMediaTime()
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        guard now - lastPreviewTime >= 1.0 / (hot ? 12 : 30.5) else { return }
        lastPreviewTime = now
        let needsFilter = aids.enabled || previewPortrait.enabled || previewStrength > 0 && (previewLook != .natural || previewTone != 0 || previewChroma != 0)
        guard needsFilter || histogramEnabled || subjectActive else { return }
        guard previewDelivery.wait(timeout: .now()) == .success else { return }
        let scale = min(1, (hot ? 640 : 1080) / max(raw.extent.width, raw.extent.height))
        let small = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let image = recorded?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) ?? previewLook.process(portraitRenderer.render(small, settings: previewPortrait, live: true), strength: previewStrength, tone: previewTone, chroma: previewChroma, preview: true)
        let subject = subjectActive ? previewContext.createCGImage(image, from: image.extent) : nil
        var mainFrame: CGImage?
        if needsFilter {
            if !aids.enabled, let subject { mainFrame = subject }
            else { mainFrame = previewContext.createCGImage(aids.overlay(image), from: image.extent) }
        }
        let frame = mainFrame
        var bins: [CGFloat]?
        if histogramEnabled && now - lastHistogramTime >= 0.2 { lastHistogramTime = now; bins = calculateHistogram(image) }
        let values = bins
        let token = activeRevision, generation = streamGeneration
        DispatchQueue.main.async {
            defer { self.previewDelivery.signal() }
            if self.revision == token, let frame { self.filteredFrame = frame }
            if self.revision == token, self.subjectGeneration == generation, let subject { self.subjectFrame = subject }
            if self.revision == token, let values { self.histogram = values }
        }
    }
    private var facing: [String: Bool] = [:]
    private var mirrorCapture: Bool {
        guard let device = input?.device else { return false }
        return facing[device.uniqueID] ?? (device.position == .front)
    }
#if FINNERA_DUO_SDK
    func updateDirections(_ directions: [String: Bool]) {
        queue.async {
            self.facing = directions
            if let c = self.videoOutput.connection(with: .video), c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = self.mirrorCapture
            }
        }
    }
#endif
    private func configurePreviewConnection() {
        guard let c = videoOutput.connection(with: .video) else { return }
        if c.isVideoOrientationSupported { c.videoOrientation = legacyOrientation }
        if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirrorCapture }
    }
    private var input: AVCaptureDeviceInput?
    private var captureRecipe = Recipe()
    private(set) var recipe = Recipe()
    private var fused: Data?
    var editSource: Data? { fused ?? original }
    var canEdit: Bool { original != nil && !pairedDraft && !busy && !recording }
    func develop(_ settings: Recipe) {
        guard canEdit, let original, let source = editSource else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let output = settings.render(source)
            DispatchQueue.main.async {
                defer { self.busy = false }
                guard let output else { self.message = "处理失败，已保留原片"; return }
                self.recipe = settings
                self.photo = output
                self.unsaved = true
                do { try self.persistDraft(output, original: original) }
                catch { self.message = error.localizedDescription }
            }
        }
    }
    private static var movieDraftURL: URL { draftURL.deletingLastPathComponent().appendingPathComponent("FinneraMovie.mov") }
    private static var draftURL: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FinneraDraft.plist") }
    override init() {
        super.init()
        defer { if photo != nil && thumbnail == nil { updateThumbnail() } }
        captureLocation.enable(UserDefaults.standard.bool(forKey:"finnera.location.enabled"))
        if FileManager.default.fileExists(atPath: Self.movieDraftURL.path) { pendingMovie = Self.movieDraftURL }
        if let data = try? Data(contentsOf: Self.draftURL), let draft = try? PropertyListDecoder().decode([String: Data].self, from: data), let image = draft["photo"] {
            if let d = draft["date"], let dates = try? PropertyListDecoder().decode([Date].self,from:d), let date = dates.first { shotDate = date }
            if let d = draft["location"], let c = try? PropertyListDecoder().decode([Double].self,from:d), c.count == 2 { shotLocation = CLLocation(latitude:c[0],longitude:c[1]) }
            fused = draft["fusion"]
            if let data = draft["recipe"], let settings = try? PropertyListDecoder().decode(Recipe.self, from: data) { recipe = settings }
            photo = image; original = draft["original"]; unsaved = true; pairedDraft = draft["live"] != nil && FileManager.default.fileExists(atPath: Self.liveURL.path)
        }
    }
    private func persistDraft(_ image: Data, original: Data?) throws {
        var draft = ["photo": image]
        draft["fusion"] = fused
        draft["recipe"] = try PropertyListEncoder().encode(recipe)
        draft["date"] = try? PropertyListEncoder().encode([shotDate])
        if let l = shotLocation { draft["location"] = try? PropertyListEncoder().encode([l.coordinate.latitude,l.coordinate.longitude]) }
        if pairedDraft { draft["live"] = Data([1]) }
        if let original = original { draft["original"] = original }
        let url = Self.draftURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(draft).write(to: url, options: .atomic)
    }
    private func removeDraft() throws {
        if FileManager.default.fileExists(atPath: Self.draftURL.path) { try FileManager.default.removeItem(at: Self.draftURL) }
    }
    @Published var unsaved = false
    @Published var front = false
    @Published var activeDevice: AVCaptureDevice?
    private var captureAngle: CGFloat = 90
    func updateCaptureAngle(_ angle: CGFloat) { queue.async { self.captureAngle = angle } }
    private var legacyOrientation: AVCaptureVideoOrientation = .portrait
    func updatePreviewAngle(_ angle: CGFloat) { queue.async {
        if #unavailable(iOS 17.0) {
            self.legacyOrientation = angle == 0 ? .landscapeRight : angle == 180 ? .landscapeLeft : angle == 270 ? .portraitUpsideDown : .portrait
            if let c = self.videoOutput.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = self.legacyOrientation }
        }
        if #available(iOS 17.0, *), let c = self.videoOutput.connection(with: .video), c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
    } }
    @Published var switching = false
    @Published var original: Data?
    @Published var flash = false
    @Published private(set) var torch = false
    func setTorch(_ enabled: Bool) {
        adjustDevice { device in
            guard device.hasTorch else { return }
            let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
            guard device.isTorchModeSupported(mode), !enabled || device.isTorchAvailable else {
                DispatchQueue.main.async { self.message = "当前镜头暂时无法补光" }
                return
            }
            device.torchMode = mode
            DispatchQueue.main.async { self.torch = enabled }
        }
    }
    @Published var flashAvailable = false
    @Published var zoom: CGFloat = 1
    @Published var minZoom: CGFloat = 1
    @Published var maxZoom: CGFloat = 1
    @Published var stops: [CGFloat] = [1]
    private var zoomScale: CGFloat = 1
    private var zoomObservation: NSKeyValueObservation?
    private var lastZoomTick: CGFloat = 1
    private func configureZoom(_ device: AVCaptureDevice, reset: Bool = true) {
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let scale: CGFloat = device.constituentDevices.first?.deviceType == .builtInUltraWideCamera ? (switches.first ?? 2) : 1
        zoomScale = scale
        let low = device.minAvailableVideoZoomFactor / scale
        let high = min(device.maxAvailableVideoZoomFactor / scale, 15)
        let marks = Array(Set(([low, 1, 2] + switches.map { $0 / scale }).filter { $0 >= low && $0 <= high })).sorted()
        if reset, (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = min(max(scale, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.unlockForConfiguration()
        }
        DispatchQueue.main.async { self.minZoom = low; self.maxZoom = high; self.stops = marks; self.flashAvailable = device.hasFlash }
        zoomObservation = device.observe(\.videoZoomFactor, options: [.initial, .new]) { [weak self] d, _ in
            let value = d.videoZoomFactor / scale
            DispatchQueue.main.async { self?.zoom = value }
        }
    }
    func setZoom(_ value: CGFloat, animated: Bool) {
        guard ready, !switching, value.isFinite else { return }
        let target = min(max(value, minZoom), maxZoom)
        if let mark = stops.first(where: { abs(log(target / $0)) < 0.025 }), abs(log(lastZoomTick / mark)) > 0.025 {
            Feedback.selection()
            lastZoomTick = mark
        } else if abs(log(target / lastZoomTick)) > 0.08 { lastZoomTick = target }
        queue.async {
            guard let d = self.input?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                if d.isRampingVideoZoom { d.cancelVideoZoomRamp() }
                let factor = LensZoom.factor(target, scale: self.zoomScale, minimum: d.minAvailableVideoZoomFactor, maximum: d.maxAvailableVideoZoomFactor)
                if animated {
                    let distance = abs(log(max(0.01, factor) / max(0.01, d.videoZoomFactor)))
                    let rate = Float(min(8, max(1.5, distance * 5)))
                    d.ramp(toVideoZoomFactor: factor, withRate: rate)
                } else {
                    d.videoZoomFactor = factor
                }
                if !animated {
                    let actual = d.videoZoomFactor / self.zoomScale
                    DispatchQueue.main.async { self.zoom = actual }
                }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
    @Published var whiteBalanceSupported = false
    @Published var manualWhiteBalance = false
    @Published var temperature: Float = 6500
    @Published var tint: Float = 0
    func applyWhiteBalance() {
        let manual = manualWhiteBalance, t = temperature, tint = tint
        adjustDevice { d in
            if manual && d.isWhiteBalanceModeSupported(.locked) {
                let raw = d.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: t, tint: tint))
                let limit = d.maxWhiteBalanceGain
                let gains = AVCaptureDevice.WhiteBalanceGains(redGain: min(limit, max(1, raw.redGain)), greenGain: min(limit, max(1, raw.greenGain)), blueGain: min(limit, max(1, raw.blueGain)))
                d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
    }
    @Published var exposureBias: Float = 0
    @Published var minBias: Float = 0
    @Published var maxBias: Float = 0
    @Published var iso: Float = 100
    @Published var minISO: Float = 100
    @Published var maxISO: Float = 100
    @Published var shutter: Double = 1.0 / 60
    @Published var minShutter: Double = 1.0 / 1000
    @Published var maxShutter: Double = 1.0 / 30
    @Published var manualSupported = false
    @Published var focusSupported = false
    @Published var focus: Float = 0.5
    @Published var manualExposure = false
    private func configurePro(_ d: AVCaptureDevice) {
        readFrameRates(d)
        DispatchQueue.main.async {
            self.minBias = d.minExposureTargetBias; self.maxBias = d.maxExposureTargetBias
            self.minISO = d.activeFormat.minISO; self.maxISO = d.activeFormat.maxISO
            self.iso = d.iso
            self.minShutter = CMTimeGetSeconds(d.activeFormat.minExposureDuration)
            self.maxShutter = CMTimeGetSeconds(d.activeFormat.maxExposureDuration)
            self.shutter = CMTimeGetSeconds(d.exposureDuration)
            self.manualSupported = d.isExposureModeSupported(.custom)
            self.focusSupported = d.isLockingFocusWithCustomLensPositionSupported
            self.whiteBalanceSupported = d.isWhiteBalanceModeSupported(.locked)
            self.manualWhiteBalance = d.whiteBalanceMode == .locked
            self.manualExposure = d.exposureMode == .custom
            self.exposureBias = d.exposureTargetBias
            self.focus = d.lensPosition
        }
    }
    func adjustDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let d = self.input?.device else { return }
            do { try d.lockForConfiguration(); defer { d.unlockForConfiguration() }; change(d) }
            catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
    func applyBias(_ value: Float) {
        exposureBias = value
        adjustDevice { d in d.setExposureTargetBias(min(max(value, d.minExposureTargetBias), d.maxExposureTargetBias), completionHandler: nil) }
    }
    func applyExposure() {
        locked = false
        let manual = manualExposure, i = iso, t = shutter
        adjustDevice { d in
            if manual && d.isExposureModeSupported(.custom) {
                let requested = CMTime(seconds: t, preferredTimescale: 1000000000)
                let duration = CMTimeMaximum(d.activeFormat.minExposureDuration, CMTimeMinimum(d.activeFormat.maxExposureDuration, requested))
                d.setExposureModeCustom(duration: duration, iso: min(max(i, d.activeFormat.minISO), d.activeFormat.maxISO), completionHandler: nil)
            } else if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        }
    }
    func applyFocus(_ value: Float) {
        focus = value
        adjustDevice { d in
            if d.isLockingFocusWithCustomLensPositionSupported { d.setFocusModeLocked(lensPosition: value, completionHandler: nil) }
        }
    }
    func autoFocus() { adjustDevice { d in if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus } } }
    @Published var ready = false
    private var wantsRunning = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    private func observeSession() {
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            let heat = ProcessInfo.processInfo.thermalState
            if heat == .serious || heat == .critical {
                self?.setTorch(false)
                self?.message = "设备温度较高，已降低预览负载"
                if heat == .critical { self?.stopStream() }
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancelDevelopment()
            self?.filteredFrame = nil
            self?.previewQueue.async { [weak self] in self?.previewContext.clearCaches(); Look.context.clearCaches() }
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] _ in
            self?.stopStream()
            DispatchQueue.main.async { self?.ready = false; self?.message = "相机会话暂时中断" }
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self = self, self.wantsRunning else { return }
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async { self.ready = running; if running && self.message == "相机会话暂时中断" { self.message = "" } }
            }
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
            self?.stopStream()
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self?.queue.async { [weak self] in
                guard let self = self else { return }
                if error?.code == .mediaServicesWereReset && self.wantsRunning && !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async { self.ready = running; if !running { self.message = error?.localizedDescription ?? "相机运行异常" } }
            }
        })
    }
    deinit { lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) } }
    @Published var busy = false
    @Published var message = ""
    private let shutterSounds = ShutterSound()
    @Published var development: PrintFrame?
    @Published private(set) var shutterPulse = 0
    private var printGeneration = 0
    @Published private(set) var thumbnail: CGImage?
    @Published var photo: Data? {
        didSet { updateThumbnail() }
    }
    func cancelDevelopment() {
        printGeneration += 1
        development = nil
    }
    private func updateThumbnail() {
        cancelDevelopment()
        guard let photo else { thumbnail = nil; return }
        DispatchQueue.global(qos: .utility).async {
            let thumb = PrintFrame.thumbnail(photo, limit: 160)
            DispatchQueue.main.async { if self.photo == photo { self.thumbnail = thumb } }
        }
    }
    private func showDevelopment(_ data: Data, ratio: CGFloat?) {
        guard UserDefaults.standard.object(forKey: "finnera.development") as? Bool ?? true else { return }
        let generation = printGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = PrintFrame.thumbnail(data, limit: 1440) else { return }
            DispatchQueue.main.async {
                guard self.printGeneration == generation else { return }
                self.development = PrintFrame(image: image, ratio: ratio)
            }
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        let cue = liveCapture ? nil : ShutterSound.Cue.select(captureRecipe)
        DispatchQueue.main.async { self.shutterFeedback(cue) }
    }
    func shutterFeedback(_ cue: ShutterSound.Cue?) {
        shutterPulse += 1
        shutterSounds.play(cue)
        Feedback.shutter()
    }
    func start() {
        queue.async { self.wantsRunning = true; self.observeSession() }
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else { DispatchQueue.main.async { self.message = "请在设置中允许相机权限" }; return }
            self.queue.async {
                guard self.wantsRunning else { return }
                if self.input == nil {
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo
                    defer { self.session.commitConfiguration() }
                    guard let device = [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera].compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first,
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                        DispatchQueue.main.async { self.message = "相机不可用" }; return
                    }
                    self.session.addInput(input); self.input = input
                    self.session.addOutput(self.output)
                    self.output.maxPhotoQualityPrioritization = .quality
                    self.videoOutput.alwaysDiscardsLateVideoFrames = true
                    self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput); self.videoOutput.setSampleBufferDelegate(self, queue: self.previewQueue); self.configurePreviewConnection() }
                    if self.session.outputs.contains(self.videoOutput) {
                        DispatchQueue.main.async { self.dataVideo = true; self.movieAvailable = true }
                    } else if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput); DispatchQueue.main.async { self.movieAvailable = true } }
                    self.refreshVideoPresets()
                    self.configureZoom(device)
                    self.configurePro(device)
                    DispatchQueue.main.async { self.activeDevice = device }
                }
                self.refreshLiveSupport()
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async {
                    self.ready = running
                    if running && self.message.contains("允许相机") { self.message = "" }
                    if !running { self.message = "无法启动相机，请检查权限或稍后重试" }
                }
            }
        }
    }
    func stop(completion: (() -> Void)? = nil) { cancelDevelopment(); setTorch(false); ready = false; queue.async { self.wantsRunning = false; self.stopStream(); if self.movieOutput.isRecording { self.movieOutput.stopRecording() }; self.session.stopRunning(); DispatchQueue.main.async { self.ready = false; completion?() } } }
    private var remaining = 0
    func capture(_ look: Look, strength: Double, tone: Double, chroma: Double, ratio: CGFloat?, series: Int = 0) {
        guard ready, !busy, !switching, !recording else { message = "相机正在准备或处理，请稍后重试"; return }
        guard !unsaved else { message = "请先保存或明确放弃上一张照片"; return }
        remaining = series
        cancelDevelopment()
        shotDate = Date(); shotLocation = captureLocation.current
        busy = true; message = ""
        if series > 0 { message = "连拍 · \(4-series)/3" }
        let mode = stack
        guard mode == .single || (!manualExposure && !liveEnabled && !flash && canBracket) else {
            busy = false; message = "多帧模式需要自动曝光，请关闭闪光灯和实况"; return
        }
        let useFlash = flash
        let useLive = liveEnabled
        let settingsSnapshot = Recipe(look: look, strength: strength, tone: tone, chroma: chroma, ratio: ratio, portrait: portrait)
        if useLive && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            busy = false
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.capture(look, strength: strength, tone: tone, chroma: chroma, ratio: ratio) } }; return
        }
        queue.async {
            guard self.wantsRunning, self.session.isRunning, self.output.connection(with: .video)?.isActive == true else { DispatchQueue.main.async { self.busy = false; self.message = "相机尚未准备就绪" }; return }
            self.captureRecipe = settingsSnapshot
            if #available(iOS 17.0, *), let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(self.captureAngle) { connection.videoRotationAngle = self.captureAngle }
            if let c = self.output.connection(with: .video) {
                if #unavailable(iOS 17.0), c.isVideoOrientationSupported { c.videoOrientation = self.legacyOrientation }
                if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = self.mirrorCapture }
            }
            let settings: AVCapturePhotoSettings
            if mode == .single {
                settings = AVCapturePhotoSettings()
                settings.photoQualityPrioritization = series > 0 ? .balanced : .quality
            } else {
                guard let device = self.input?.device, self.output.maxBracketedCapturePhotoCount >= 3,
                      let stack = mode.settings(device: device) else {
                    DispatchQueue.main.async { self.busy = false; self.message = "当前镜头不支持多帧曝光" }
                    return
                }
                settings = stack
                DispatchQueue.main.async { self.message = "请保持稳定 · 0/3" }
            }
            self.frames.removeAll()
            self.activeStack = mode
            if useLive && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && self.audioInput == nil, let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic) {
                self.session.beginConfiguration(); if self.session.canAddInput(input) { self.session.addInput(input); self.audioInput = input }; self.session.commitConfiguration(); self.refreshLiveSupport()
            }
            self.liveCapture = useLive && self.output.isLivePhotoCaptureEnabled && self.output.isLivePhotoCaptureSupported
            if useLive && !self.liveCapture { DispatchQueue.main.async { self.busy = false; self.message = "当前配置不支持实况照片" }; return }
            self.liveStill = nil; self.liveMovie = nil
            if self.liveCapture { settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov") }
            if useFlash && self.output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let original = photo.fileDataRepresentation()
        if liveCapture { liveStill = error == nil ? original : nil; return }
        if let original {
            let bias = (photo.bracketSettings as? AVCaptureAutoExposureBracketedStillImageSettings)?.exposureTargetBias ?? 0
            frames.append(ExposureFrame(data: original, bias: bias))
            if activeStack != .single {
                let count = frames.count
                DispatchQueue.main.async { self.message = count == 3 ? "正在对齐合成…" : "请保持稳定 · \(count)/3" }
            }
        }
    }

    private func resolveStill(_ error: Error?) {
        let snapshot = captureRecipe, mode = activeStack
        let captured = frames
        frames.removeAll()
        guard let original = captured.first?.data else {
            DispatchQueue.main.async { self.busy = false; self.message = error?.localizedDescription ?? "未收到有效照片" }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var base: Data?
            if mode != .single, captured.count == 3, let merged = Fusion.combine(captured, mode: mode) {
                base = Look.context.jpegRepresentation(of: merged, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                    options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.99])
            }
            let master = base
            let data = snapshot.render(master ?? original)
            DispatchQueue.main.async {
                self.busy = false
                self.message = mode != .single && master == nil ? "无法可靠合成，已保留单帧" : ""
                if data == nil { self.message = "处理失败，已保留原片" }
                self.recipe = snapshot
                self.fused = master
                self.photo = data ?? original
                if self.remaining <= 1 { self.showDevelopment(data ?? original, ratio: snapshot.ratio) }
                self.original = original
                self.unsaved = true
                do { try self.persistDraft(data ?? original, original: original) }
                catch { self.message = "草稿写入失败，请立即保存照片：\(error.localizedDescription)"; self.remaining = 0; return }
                if self.remaining > 0 && data != nil && error == nil {
                    let count = self.remaining
                    self.remaining = 0
                    self.save(continueSeries: count - 1)
                }
            }
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL, duration: CMTime, photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if error == nil { liveMovie = outputFileURL } else { try? FileManager.default.removeItem(at: outputFileURL) }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard liveCapture else { resolveStill(error); return }
        let still = liveStill, movie = liveMovie
        liveCapture = false; liveStill = nil; liveMovie = nil
        DispatchQueue.main.async {
            defer { self.busy = false }
            guard error == nil, let still = still, let movie = movie else {
                if let movie { try? FileManager.default.removeItem(at: movie) }
                if let still { self.acceptDualPhoto(still); self.message = "实况视频不可用，已保留照片" }
                else { self.message = error?.localizedDescription ?? "实况照片拍摄失败" }
                return
            }
            do {
                try FileManager.default.createDirectory(at: Self.liveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: Self.liveURL.path) { try FileManager.default.removeItem(at: Self.liveURL) }
                try FileManager.default.moveItem(at: movie, to: Self.liveURL)
                self.fused = nil
                self.recipe = Recipe()
                self.pairedDraft = true
                try self.persistDraft(still, original: still)
                self.photo = still; self.original = still; self.unsaved = true; self.message = "实况照片已拍摄"
                self.showDevelopment(still, ratio: nil)
            } catch { self.pairedDraft = false; self.acceptDualPhoto(still); self.message = error.localizedDescription }
        }
    }
    func discard() { guard !busy else { return }; do { try removeDraft(); if FileManager.default.fileExists(atPath: Self.liveURL.path) { try FileManager.default.removeItem(at: Self.liveURL) }; pairedDraft = false; unsaved = false; photo = nil; original = nil; fused = nil; message = "" } catch { message = error.localizedDescription } }
    func flip() {
        guard ready, !busy, !switching, !recording else { message = "相机正在准备或处理，请稍后重试"; return }
        switching = true
        setTorch(false)
        let next: AVCaptureDevice.Position = front ? .back : .front
        queue.async {
            defer { DispatchQueue.main.async { self.switching = false } }
            guard let old = self.input,
                  let d = AVCaptureDevice.DiscoverySession(deviceTypes: next == .back ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera] : [.builtInWideAngleCamera, .builtInUltraWideCamera], mediaType: .video, position: next).devices.first,
                  let new = try? AVCaptureDeviceInput(device: d) else { DispatchQueue.main.async { self.message = "目标镜头不可用" }; return }
            self.session.beginConfiguration()
            self.session.removeInput(old)
            guard self.session.canAddInput(new) else {
                if self.session.canAddInput(old) { self.session.addInput(old) } else { self.input = nil }
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.message = "镜头切换失败" }
                return
            }
            self.session.addInput(new); self.input = new
            self.configurePreviewConnection()
            self.session.commitConfiguration()
            self.refreshLiveSupport(); self.refreshVideoPresets(); self.configureZoom(d); self.configurePro(d)
            DispatchQueue.main.async { self.front = next == .front; self.flash = false; self.locked = false; self.activeDevice = d }
        }
    }
    @Published var locked = false
    @Published var marker: CGPoint?
    private var markerID = UUID()
    func showFocus(_ position: CGPoint) {
        let token = UUID()
        markerID = token
        marker = position
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if self.markerID == token { self.marker = nil }
        }
    }
    func resetPro() {
        locked = false
        manualExposure = false; manualWhiteBalance = false
        autoFocus(); applyWhiteBalance(); applyExposure(); applyBias(0)
    }
    func lockAt(_ point: CGPoint) {
        guard !manualExposure, stack == .single else { message = "请先切换至标准自动曝光"; return }
        adjustDevice { d in
            guard d.isFocusModeSupported(.autoFocus), d.isExposureModeSupported(.autoExpose),
                  d.isFocusPointOfInterestSupported, d.isExposurePointOfInterestSupported else {
                DispatchQueue.main.async { self.message = "当前镜头不支持定点锁定" }
                return
            }
            // Single-shot AF and AE lock automatically after convergence.
            d.focusPointOfInterest = point
            d.exposurePointOfInterest = point
            d.focusMode = .autoFocus
            d.exposureMode = .autoExpose
            DispatchQueue.main.async { self.locked = true; Feedback.selection() }
        }
    }
    func focusAt(_ point: CGPoint) {
        locked = false
        let manual = manualExposure
        adjustDevice { d in
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus) { d.focusPointOfInterest = point; d.focusMode = .autoFocus }
            if d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) && !manual { d.exposurePointOfInterest = point; d.exposureMode = .continuousAutoExposure }
        }
    }
    private func metadataJPEG(_ data: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil), let type = CGImageSourceGetType(source) else { return data }
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer,type,1,nil) else { return data }
        var properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] ?? [:]
        let originalProps = shotProperties
        for key in [kCGImagePropertyTIFFDictionary,kCGImagePropertyExifDictionary] {
            if let value = originalProps[key as String] { properties[key as String] = value }
        }
        if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String:Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = properties[kCGImagePropertyPixelWidth as String]
            exif[kCGImagePropertyExifPixelYDimension as String] = properties[kCGImagePropertyPixelHeight as String]
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String:Any] ?? [:]
        tiff[kCGImagePropertyTIFFModel as String] = shotModel
        tiff[kCGImagePropertyTIFFMake as String] = "Apple"
        tiff.removeValue(forKey:kCGImagePropertyTIFFOrientation as String)
        properties[kCGImagePropertyTIFFDictionary as String] = tiff
        if let l = shotLocation {
            properties[kCGImagePropertyGPSDictionary as String] = [kCGImagePropertyGPSLatitude as String:abs(l.coordinate.latitude),kCGImagePropertyGPSLatitudeRef as String:l.coordinate.latitude >= 0 ? "N":"S",kCGImagePropertyGPSLongitude as String:abs(l.coordinate.longitude),kCGImagePropertyGPSLongitudeRef as String:l.coordinate.longitude >= 0 ? "E":"W"]
        } else { properties.removeValue(forKey:kCGImagePropertyGPSDictionary as String) }
        CGImageDestinationAddImageFromSource(dest,source,0,properties as CFDictionary)
        return CGImageDestinationFinalize(dest) ? buffer as Data : data
    }
    func save(continueSeries: Int = 0) {
        guard let data = photo, unsaved, !busy else { return }
        let paired = pairedDraft ? Self.liveURL : nil
        let date = shotDate, location = shotLocation
        let export = paired == nil ? metadataJPEG(data) : data
        busy = true
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.busy = false; self.message = "请在设置中允许添加照片" }; return
            }
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = date; request.location = location
                request.addResource(with: .photo, data: export, options: nil)
                if let paired = paired { request.addResource(with: .pairedVideo, fileURL: paired, options: nil) }
            } completionHandler: { success, error in
                var archiveError: String?
                if success {
                    do { try JournalCaptureArchive.store(export) }
                    catch { archiveError = error.localizedDescription }
                }
                let archiveFailure = archiveError
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = success ? (archiveFailure == nil ? "已保存到相册" : "已保存到相册，但 App 内归档失败") : (error?.localizedDescription ?? "保存失败")
                    if success { self.unsaved = false; self.pairedDraft = false; do { try self.removeDraft(); if let paired = paired { try FileManager.default.removeItem(at: paired) } } catch { self.message = "照片已保存，但草稿清理失败" }; if Feedback.enabled && continueSeries == 0 { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
                    if success && continueSeries > 0 && self.ready && !self.switching {
                        let recipe = self.recipe
                        self.capture(recipe.look, strength: recipe.strength, tone: recipe.tone, chroma: recipe.chroma, ratio: recipe.ratio, series: continueSeries)
                    }
                }
            }
        }
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onFocus: (CGPoint) -> Void
    let device: AVCaptureDevice?
    let onRotation: (CGFloat) -> Void
    let onPreviewRotation: (CGFloat) -> Void
    var controls: Camera? = nil
    func makeCoordinator() -> Coordinator { Coordinator(onFocus) }
    final class Coordinator: NSObject {
        weak var camera: Camera?
        var action: (CGPoint) -> Void
        var rotation: AnyObject?
        var direction: AnyObject?
#if FINNERA_DUO_SDK
        var facing: [String: Bool] = [:]
        func mirror(_ view: PreviewView) {
            guard let c = view.preview.connection, c.isVideoMirroringSupported,
                  let device = camera?.activeDevice else { return }
            let value = facing[device.uniqueID] ?? (device.position == .front)
            if c.isVideoMirrored != value {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = value
            }
        }
#endif
        var observations: [NSKeyValueObservation] = []
        weak var monitoredDevice: AVCaptureDevice?
        init(_ action: @escaping (CGPoint) -> Void) { self.action = action }
        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let v = gesture.view as? PreviewView else { return }
            camera?.showFocus(gesture.location(in: v))
            action(v.preview.captureDevicePointConverted(fromLayerPoint: gesture.location(in: v)))
        }
    }
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            let listener = context.coordinator
            listener.camera = controls
            listener.direction = AVCaptureDeviceDirectionCoordinator(
                view: view,
                deviceTypes: [.builtInOuterUltraWideCamera, .builtInInnerUltraWideCamera, .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera],
                changeHandler: { [weak view, weak listener] map in
                    guard let listener, let view else { return }
                    var facing: [String: Bool] = [:]
                    for device in map.forwardFacingDeviceDescriptors { facing[device.uniqueID] = true }
                    for device in map.backwardFacingDeviceDescriptors { facing[device.uniqueID] = false }
                    listener.facing = facing
                    listener.camera?.updateDirections(facing)
                    listener.mirror(view)
                }
            )
        }
#endif
        view.preview.videoGravity = .resizeAspectFill
        if let controls {
            controls.previewView = view
            view.isUserInteractionEnabled = false
        } else {
            // The stand-alone tutorial preview has no controls over it.
            view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        }
        return view
    }
    func updateUIView(_ view: PreviewView, context: Context) {
        context.coordinator.camera = controls
        controls?.previewView = view
#if FINNERA_DUO_SDK
        if !context.coordinator.facing.isEmpty { context.coordinator.mirror(view) }
#endif
        if #unavailable(iOS 17.0), let orientation = view.window?.windowScene?.interfaceOrientation, orientation != .unknown,
           let c = view.preview.connection, c.isVideoOrientationSupported {
            let angle: CGFloat = orientation == .landscapeLeft ? 180 : orientation == .landscapeRight ? 0 : orientation == .portraitUpsideDown ? 270 : 90
            let desired = AVCaptureVideoOrientation(rawValue: orientation.rawValue) ?? .portrait
            if c.videoOrientation != desired || context.coordinator.monitoredDevice !== device {
                context.coordinator.monitoredDevice = device
                c.videoOrientation = desired
                onPreviewRotation(angle)
            }
        }
        if #available(iOS 17.0, *), let device = device, context.coordinator.monitoredDevice !== device {
            let c = context.coordinator
            c.monitoredDevice = device
            c.observations.removeAll()
            let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: view.preview)
            c.rotation = rotation
            c.observations = [
                rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak view] coordinator, _ in
                    DispatchQueue.main.async {
                        let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                        if let connection = view?.preview.connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                        onPreviewRotation(angle)
                    }
                },
                rotation.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { coordinator, _ in
                    onRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
                }
            ]
        }
    }
}

enum CameraBody: String, CaseIterable {
    case modern = "F1", digital = "C200", midnight = "C300", analog = "F35", portrait = "P85"
    var title: String {
        switch self { case .modern: return "原生"; case .digital: return "银白 CCD"; case .midnight: return "深蓝 CCD"; case .analog: return "35mm 胶片"; case .portrait: return "柔光人像" }
    }
    var look: Look {
        switch self { case .modern: return .natural; case .digital: return .ccd; case .midnight: return .warm; case .analog: return .film; case .portrait: return .portrait }
    }
    var accent: Color {
        switch self { case .modern: return .white; case .digital: return .white; case .midnight: return .blue; case .analog: return .orange; case .portrait: return .pink }
    }
    var ratio: CGFloat { self == .analog ? 2.0 / 3.0 : 3.0 / 4.0 }
}
final class DualCaptureBridge: ObservableObject {
    weak var view: DualPreviewView?
    @Published var paused = false
    @Published var elapsed = 0
    @Published var ready = false
    @Published var recording = false
    @Published var busy = false
}
final class DualPreviewView: UIView, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    weak var bridge: DualCaptureBridge?
    var onPhoto: ((Data) -> Void)?
    var onMovie: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    private let rearOutput = AVCaptureVideoDataOutput(), frontOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioConnected = false
    private let ci = CIContext()
    private var rearFrame: CIImage?, frontFrame: CIImage?
    private var primary = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var grade = Recipe()
    private var lastDraw: CFTimeInterval = 0
    private let delivery = DispatchSemaphore(value: 1)
    private let gradedLayer = CALayer()
    private var latestGrade = Recipe()
    private var split = false
    private var orientation: AVCaptureVideoOrientation?
    func apply(_ recipe: Recipe, split: Bool) {
        if self.split != split { self.split = split; setNeedsLayout() }
        if latestGrade != recipe {
            latestGrade = recipe
            gradedLayer.contents = nil
            work.async { self.grade = recipe }
        }
    }
    private var composition = CGRect(x: 0.64, y: 0.1, width: 0.32, height: 0.24)
    private var frontMain = false
    private var canvasAspect: CGFloat = 9.0 / 16.0
    private var writer: MovieRecorder?
    private var movieURL: URL?
    func pause() {
        guard let bridge, bridge.recording, !bridge.busy else { return }
        bridge.paused.toggle()
        let paused = bridge.paused
        work.async { self.writer?.paused = paused }
    }
    private func fit(_ image: CIImage, into rect: CGRect) -> CIImage {
        let e = image.extent
        let scale = max(rect.width / e.width, rect.height / e.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(by: CGAffineTransform(translationX: rect.midX - scaled.extent.midX, y: rect.midY - scaled.extent.midY)).cropped(to: rect)
    }
    private func composite(size: CGSize) -> CIImage? {
        guard let rear = rearFrame, let front = frontFrame, abs(rearTime - frontTime) < 0.35 else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        let inset = CGRect(x: composition.minX * size.width, y: (1 - composition.maxY) * size.height, width: composition.width * size.width, height: composition.height * size.height)
        let main = CGRect(x: primary.minX * size.width, y: (1 - primary.maxY) * size.height,
                          width: primary.width * size.width, height: primary.height * size.height)
        let combined = fit(frontMain ? rear : front, into: inset)
            .composited(over: fit(frontMain ? front : rear, into: main)).cropped(to: bounds)
        return grade.look.process(combined, strength: grade.strength, tone: grade.tone, chroma: grade.chroma)
    }
    private func outputSize() -> CGSize {
        let w = canvasAspect >= 1 ? 1280 : 720
        let h = max(2, Int((CGFloat(w) / max(0.3, canvasAspect)) / 2) * 2)
        return CGSize(width: w, height: h)
    }
    func takePhoto() {
        bridge?.busy = true
        work.async {
            guard let image = self.composite(size: self.outputSize()), let data = self.ci.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) else { DispatchQueue.main.async { self.bridge?.busy = false; self.onError?("双摄画面尚未就绪") }; return }
            DispatchQueue.main.async { self.bridge?.busy = false; self.onPhoto?(data) }
        }
    }
    func toggleMovie(hevc: Bool) {
        bridge?.busy = true
        if bridge?.recording == false && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.toggleMovie(hevc: hevc) } }; return
        }
        work.async {
            if self.writer != nil { self.finishMovie(); return }
            guard !self.stopped && !self.failed else { DispatchQueue.main.async { self.bridge?.busy = false }; return }
            do {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                guard self.session.isRunning else { throw MovieRecorder.Failure.empty }
                if !self.audioConnected && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { self.connectAudio() }
                let sound = self.audioConnected && self.audioOutput.connection(with: .audio)?.isActive == true
                self.writer = try MovieRecorder(url: url, hevc: hevc, sound: sound)
                self.movieURL = url
                DispatchQueue.main.async {
                    self.bridge?.elapsed = 0; self.bridge?.paused = false
                    self.bridge?.recording = true; self.bridge?.busy = false
                    if !sound { self.onError?("麦克风不可用，正在静音录像") }
                }
            } catch { DispatchQueue.main.async { self.bridge?.busy = false; self.onError?(error.localizedDescription) } }
        }
    }
    private func finishMovie(_ failure: Error? = nil) {
        guard let writer, let url = movieURL else { return }
        self.writer = nil; movieURL = nil
        DispatchQueue.main.async { self.bridge?.busy = true }
        writer.finish { error in
            DispatchQueue.main.async {
                self.bridge?.recording = false; self.bridge?.busy = false; self.bridge?.paused = false
                if let error {
                    self.onError?((failure ?? error).localizedDescription)
                    try? FileManager.default.removeItem(at: url)
                } else {
                    self.onMovie?(url)
                    if let failure { self.onError?(failure.localizedDescription) }
                }
            }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            do { try writer?.appendAudio(sampleBuffer) } catch { finishMovie(error) }
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard !stopped, !failed, !suspended else { return }
        let now = CACurrentMediaTime()
        display(sampleBuffer, rearCamera: output === rearOutput)
        if output === rearOutput { rearFrame = image; rearTime = now }
        else { frontFrame = image; frontTime = now }
        guard rearFrame != nil, frontFrame != nil else { return }
        if !streaming {
            streaming = true
            DispatchQueue.main.async {
                guard self.bridge?.view === self else { return }
                self.status.text = nil
                self.bridge?.ready = true
            }
        }
        guard output === rearOutput else { return }
        let settings = grade
        if settings != Recipe(), now - lastDraw > 1.0 / 20, delivery.wait(timeout: .now()) == .success {
            lastDraw = now
            let size = outputSize()
            let image = composite(size: CGSize(width: size.width / 2, height: size.height / 2))
            let preview = image.flatMap { ci.createCGImage($0, from: $0.extent) }
            DispatchQueue.main.async {
                if self.latestGrade == settings {
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    self.gradedLayer.contents = preview
                    CATransaction.commit()
                }
                self.delivery.signal()
            }
        }
        guard let writer, !writer.paused, let composite = composite(size: outputSize()) else { return }
        do {
            let previous = Int(writer.elapsed)
            try writer.append(composite, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), context: ci)
            let seconds = Int(writer.elapsed)
            if previous != seconds { DispatchQueue.main.async { self.bridge?.elapsed = seconds } }
        } catch { finishMovie(error) }
    }

    private let session = AVCaptureMultiCamSession()
    private let work = DispatchQueue(label: "finnera.multicam")
    // Display the exact two capture streams, avoiding extra preview connections.
    private let rear = AVSampleBufferDisplayLayer()
    private let front = AVSampleBufferDisplayLayer()
    private let rearDelivery = DispatchSemaphore(value: 1)
    private let frontDelivery = DispatchSemaphore(value: 1)

    private func display(_ sample: CMSampleBuffer, rearCamera: Bool) {
        let target = rearCamera ? rear : front
        if #available(iOS 17, *) {
            let renderer = target.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            if renderer.isReadyForMoreMediaData { renderer.enqueue(sample) }
        } else {
            let slot = rearCamera ? rearDelivery : frontDelivery
            guard slot.wait(timeout: .now()) == .success else { return }
            DispatchQueue.main.async {
                defer { slot.signal() }
                if target.status == .failed { target.flush() }
                if target.isReadyForMoreMediaData { target.enqueue(sample) }
            }
        }
    }
    private let status = UILabel()
    private var rearTime = 0.0, frontTime = 0.0
    private var devices: DualDevices?
    private var suspended = false
    private var streaming = false
    private var stopped = false
    private var failed = false
    private var watchdog: DispatchSourceTimer?
    private var configured = false
    private var swapped = false
    var onFailure: (() -> Void)?
    private var insetAnchor = CGPoint(x: 1, y: 0)
    private var insetScale: CGFloat = 1
    private var interactionArea = CGRect.zero

    func setInteractionArea(_ area: CGRect) {
        guard area.width > 0, area.height > 0, area != interactionArea else { return }
        interactionArea = area
        setNeedsLayout()
    }
    private var insetBounds: CGRect {
        let available = interactionArea.intersection(bounds)
        if available.isEmpty { return bounds.inset(by: safeAreaInsets) }
        return available.insetBy(dx: min(4, available.width / 4), dy: min(4, available.height / 4))
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        rear.videoGravity = .resizeAspectFill; front.videoGravity = .resizeAspectFill
        layer.addSublayer(rear); layer.addSublayer(front); layer.addSublayer(gradedLayer)
        rear.masksToBounds = true; front.masksToBounds = true; front.cornerRadius = 16
        status.text = NSLocalizedString("正在连接双摄…", comment: "")
        status.textColor = .white; status.textAlignment = .center; status.numberOfLines = 0
        addSubview(status)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 && bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        gradedLayer.frame = bounds
        let main = swapped ? front : rear, inset = swapped ? rear : front
        main.frame = bounds; main.cornerRadius = 0
        inset.cornerRadius = 16; inset.masksToBounds = true
        layer.insertSublayer(inset, above: main)
        inset.frame = Framing.inset(in: insetBounds, anchor: insetAnchor, scale: insetScale,
                                    landscape: bounds.width > bounds.height)
        if split {
            let edge: CGRectEdge = bounds.width > bounds.height ? .minXEdge : .minYEdge
            let pair = bounds.divided(atDistance: (edge == .minXEdge ? bounds.width : bounds.height) / 2, from: edge)
            main.frame = pair.slice; inset.frame = pair.remainder; inset.cornerRadius = 0
        }
        status.frame = bounds.insetBy(dx: 24, dy: 24)
        let normalized = CGAffineTransform(scaleX: 1 / bounds.width, y: 1 / bounds.height)
        let rect = inset.frame.applying(normalized), full = main.frame.applying(normalized)
        let swap = swapped, aspect = bounds.width / bounds.height
        let direction = window?.windowScene?.interfaceOrientation ?? .portrait
        let desired = AVCaptureVideoOrientation(rawValue: direction.rawValue) ?? .portrait
        work.async {
            self.composition = rect; self.primary = full; self.frontMain = swap; self.canvasAspect = aspect
            self.orient(desired)
        }
    }
    private func orient(_ angle: AVCaptureVideoOrientation) {
        guard configured, orientation != angle else { return }
        for c in session.connections where c.isVideoOrientationSupported { c.videoOrientation = angle }
        orientation = angle
        rearFrame = nil; frontFrame = nil
        rearTime = CACurrentMediaTime(); frontTime = rearTime
    }
    func containsInset(_ point: CGPoint) -> Bool {
        (swapped ? rear : front).frame.contains(point)
    }
    func pinchTarget(at point: CGPoint) -> DualPinchTarget {
        DualPinchTarget.select(split: split, swapped: swapped, onSecondary: containsInset(point))
    }
    private var clearReadout: DispatchWorkItem?
    func zoomLens(_ lens: DualPinchTarget, by scale: CGFloat) {
        guard scale.isFinite, scale > 0, scale != 1, lens != .insetSize else { return }
        work.async {
            guard let pair = self.devices, self.streaming, !self.failed, !self.stopped else { return }
            let device = lens == .rearLens ? pair.rear : pair.front
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let value = LensZoom.factor(device.videoZoomFactor, scale: scale,
                                            minimum: device.minAvailableVideoZoomFactor,
                                            maximum: device.maxAvailableVideoZoomFactor)
                if device.videoZoomFactor != value { device.videoZoomFactor = value }
                let readback = device.videoZoomFactor
                DispatchQueue.main.async {
                    guard self.bridge?.view === self, self.bridge?.ready == true else { return }
                    self.clearReadout?.cancel()
                    self.status.text = Double(readback).formatted(.number.precision(.fractionLength(1))) + "×"
                    let clear = DispatchWorkItem { [weak self] in self?.status.text = nil }
                    self.clearReadout = clear
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: clear)
                }
            } catch { DispatchQueue.main.async { self.onError?(error.localizedDescription) } }
        }
    }
    func moveInset(_ delta: CGPoint) {
        guard !split else { return }
        let frame = (swapped ? rear : front).frame
        let dx = insetBounds.width - frame.width
        let dy = insetBounds.height - frame.height
        if dx > 0 { insetAnchor.x = max(0, min(1, insetAnchor.x + delta.x / dx)) }
        if dy > 0 { insetAnchor.y = max(0, min(1, insetAnchor.y + delta.y / dy)) }
        setNeedsLayout()
    }
    func resizeInset(_ factor: CGFloat) {
        guard !split else { return }
        insetScale = max(0.65, min(1.8, insetScale * factor))
        setNeedsLayout()
    }
    func swapCameras() {
        swapped.toggle(); setNeedsLayout()
    }
    func start() {
        work.async {
            guard !self.configured, !self.stopped else { return }
            self.configured = true
            let pairs = AVCaptureMultiCamSession.isMultiCamSupported ? DualDevices.discover() : []
            guard !pairs.isEmpty else { self.fail("当前镜头组合不支持同时取景"); return }
            var reason = "无法连接前后摄像头"
            for pair in pairs {
                guard self.connect(pair) else { continue }
                // Pressure cost is a prediction, hardware cost is a hard limit.
                if self.session.hardwareCost > 1 || self.session.systemPressureCost > 1 {
                    self.session.beginConfiguration()
                    for case let input as AVCaptureDeviceInput in self.session.inputs {
                        if !DualDevices.configure(input, width: 1280, fps: 24) {
                            _ = DualDevices.configure(input, width: 1280, fps: 30)
                        }
                    }
                    self.session.commitConfiguration()
                }
                guard self.session.hardwareCost <= 1 else { reason = "双摄超出设备负载"; continue }
                self.session.startRunning()
                guard self.session.isRunning else { reason = "双摄启动失败"; continue }
                DispatchQueue.main.async { self.setNeedsLayout() }
                self.devices = pair
                self.monitorFrames(pair)
                return
            }
            self.fail(reason)
        }
    }

    private func connect(_ pair: DualDevices) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for output in session.outputs { session.removeOutput(output) }
        for input in session.inputs { session.removeInput(input) }
        for device in [pair.rear, pair.front] {
            guard let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return false }
            session.addInputWithNoConnections(input)
            guard DualDevices.configure(input, width: 1920, fps: 30) ||
                  DualDevices.configure(input, width: 1280, fps: 24),
                  let port = input.ports.first(where: { $0.mediaType == .video }) else { return false }
            let output = device.position == .back ? rearOutput : frontOutput
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else { return false }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else { return false }
            session.addConnection(connection)
            if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device.position == .front
            }
            output.setSampleBufferDelegate(self, queue: work)
        }
        return true
    }

    private func monitorFrames(_ pair: DualDevices) {
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now() + 5, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped, !self.failed, !self.suspended else { return }
            let critical = [pair.rear, pair.front].contains {
                let level = $0.systemPressureState.level
                return level == .critical || level == .shutdown
            }
            if critical || ProcessInfo.processInfo.thermalState == .critical {
                self.fail("温度或系统负载过高，已退出双摄")
            } else if !self.streaming || CACurrentMediaTime() - min(self.rearTime, self.frontTime) > 3 {
                self.fail(self.rearTime < self.frontTime ? "后置摄像头画面中断" :
                          self.frontTime < self.rearTime ? "前置摄像头画面中断" : "双摄画面中断")
            }
        }
        watchdog = timer
        timer.resume()
    }
    // Keep the chosen pair, framing and lens zoom across a media sheet.
    // Stop capture and its timeout together so browsing cannot trigger a failure.
    func setBrowsing(_ visible: Bool) {
        if visible {
            bridge?.ready = false
            clearReadout?.cancel()
            status.text = NSLocalizedString("正在连接双摄…", comment: "")
        }
        work.async {
            guard let pair = self.devices, !self.failed, !self.stopped, self.suspended != visible else { return }
            self.suspended = visible
            if visible {
                self.watchdog?.cancel()
                self.watchdog = nil
                self.session.stopRunning()
                self.rearFrame = nil; self.frontFrame = nil
                self.streaming = false
                DispatchQueue.main.async { if self.bridge?.view === self { self.bridge?.ready = false } }
            } else {
                self.session.startRunning()
                guard self.session.isRunning else { self.fail("双摄启动失败"); return }
                self.monitorFrames(pair)
            }
        }
    }
    private func connectAudio() {
        guard !audioConnected, let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return }
        session.addInputWithNoConnections(input)
        guard session.canAddOutput(audioOutput), let port = input.ports.first(where: { $0.mediaType == .audio }) else { session.removeInput(input); return }
        session.addOutputWithNoConnections(audioOutput)
        let connection = AVCaptureConnection(inputPorts: [port], output: audioOutput)
        guard session.canAddConnection(connection) else { session.removeOutput(audioOutput); session.removeInput(input); return }
        session.addConnection(connection)
        audioOutput.setSampleBufferDelegate(self, queue: work)
        audioConnected = true
    }
    private func fail(_ reason: String) {
        guard !failed, !stopped else { return }
        failed = true
        DispatchQueue.main.async {
            guard self.bridge?.view === self else { return }
            self.onError?(NSLocalizedString(reason, comment: ""))
            self.onFailure?()
        }
    }
    func stop(completion: (() -> Void)? = nil) {
        if bridge?.view === self { bridge?.ready = false }
        work.async {
            if self.stopped {
                DispatchQueue.main.async { completion?() }
                return
            }
            self.stopped = true
            self.devices = nil
            self.watchdog?.cancel()
            self.watchdog = nil
            if self.writer != nil { self.finishMovie() }
            if self.session.isRunning { self.session.stopRunning() }
            self.session.beginConfiguration()
            for output in self.session.outputs { self.session.removeOutput(output) }
            for input in self.session.inputs { self.session.removeInput(input) }
            self.session.commitConfiguration()
            self.frontFrame = nil; self.rearFrame = nil
            DispatchQueue.main.async { completion?() }
        }
    }
}
struct DualPreview: UIViewRepresentable {
    let bridge: DualCaptureBridge
    let grade: Recipe
    let split: Bool
    let onPhoto: (Data) -> Void
    let onMovie: (URL) -> Void
    let onError: (String) -> Void
    let onFailure: () -> Void
    func makeUIView(context: Context) -> DualPreviewView { let v = DualPreviewView(); v.bridge = bridge; bridge.view = v; v.onPhoto = onPhoto; v.onMovie = onMovie; v.onError = onError; v.onFailure = onFailure; v.start(); return v }
    func updateUIView(_ uiView: DualPreviewView, context: Context) {
        uiView.onPhoto = onPhoto
        uiView.onFailure = onFailure
        uiView.apply(grade, split: split)
    }
    static func dismantleUIView(_ uiView: DualPreviewView, coordinator: ()) { uiView.stop() }
}
final class CameraLevel: ObservableObject {
    private let motion = CMMotionManager()
    @Published private(set) var angle: Double = 0
    @Published private(set) var available = false
    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        available = true; motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let gravity = data?.gravity else { return }
            let raw = atan2(gravity.x, -gravity.y) * 180 / .pi
            guard raw.isFinite, hypot(gravity.x, gravity.y) > 0.15 else { self.available = false; return }
            self.available = true; self.angle = raw - (raw / 90).rounded() * 90
        }
    }
    func stop() { motion.stopDeviceMotionUpdates(); available = false }
    deinit { motion.stopDeviceMotionUpdates() }
}
struct CameraScreen: View {
    @StateObject private var camera = Camera()
    @State private var showJournal = false
    @State private var showJournalLibrary = false
    @State private var showBlankJournal = false
    @State private var showLibrary = false
    @State private var reviewMovie = false
    @State private var burst = false
    @Namespace private var origin
    @AppStorage("finnera.location.enabled") private var locationEnabled = false
    @State private var showPhotoInfo = false
    @StateObject private var dualCapture = DualCaptureBridge()
    @StateObject private var level = CameraLevel()
    @AppStorage("finnera.level.enabled") private var showLevel = false
    @State private var look = Look.natural
    @State private var lookCategory = "全部"
    @AppStorage("finnera.look.favorites") private var favoriteLooks = ""
    private var favoriteSet: Set<String> { Set(favoriteLooks.split(separator: "|").map(String.init)) }
    private var visibleLooks: [Look] {
        switch lookCategory {
        case "收藏": return Look.allCases.filter { favoriteSet.contains($0.rawValue) }
        case "胶片", "数码", "人像", "电影", "风景": return Look.allCases.filter { $0.category == lookCategory }
        default: return Look.allCases
        }
    }
    private func toggleFavorite(_ item: Look) {
        var set = favoriteSet
        if set.contains(item.rawValue) { set.remove(item.rawValue) } else { set.insert(item.rawValue) }
        favoriteLooks = set.sorted().joined(separator: "|")
    }
    @State private var dragStart: CGFloat?
    @State private var showDial = false
    @State private var strength = 1.0
    @State private var tone = 0.0
    @State private var chroma = 0.0
    @State private var showPalette = false
    @State private var showColorFineTune = false
    @State private var showOriginal = false
    @State private var bodyStyle = CameraBody.modern
    @State private var showBodies = false
    @State private var grid = false
    @AppStorage("finnera.development") private var animatePrint = true
    @AppStorage(ShutterSound.key) private var shutterEffects = true
    @AppStorage(Feedback.key) private var haptics = true
    @State private var showHistogram = false
    @State private var selectedRatio: CGFloat? = nil
    private var effectiveRatio: CGFloat? { (videoMode || camera.liveEnabled) ? nil : (selectedRatio ?? bodyStyle.ratio) }
    @AppStorage("finnera.onboarding.completed") private var tutorialDone = false
    @State private var showTutorial = false
    @State private var tutorialPage = 0
    @State private var showPro = false
    @State private var subjectEnabled = false
    @State private var subjectAvailable = false
    @State private var splitDual = false
    @State private var dual = false
    @State private var dualChanging = false
    @State private var editing = false
    @State private var showPhoto = false
    @State private var videoMode = false
    @State private var recordingStarted: Date?
    @State private var timerSeconds = 0
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    private func cancelCountdown() { countdownTask?.cancel(); countdownTask = nil; countdown = 0 }
    private func triggerShutter() {
        guard camera.ready, !camera.busy, !camera.switching, !camera.unsaved, !dual, !dualChanging else {
            camera.message = camera.unsaved ? "请先保存或放弃上一张照片" : "相机尚未就绪，请稍后重试"; return
        }
        if countdown > 0 { cancelCountdown(); return }
        if timerSeconds == 0 { takePhoto(); return }
        countdown = timerSeconds
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                countdown -= 1
            }
            countdownTask = nil
            if !dual && !dualChanging && scenePhase == .active && camera.ready && !camera.busy && !camera.switching && !camera.unsaved { takePhoto() }
        }
    }
    private func takePhoto() { camera.capture(look, strength: strength, tone: tone, chroma: chroma, ratio: effectiveRatio, series: burst && !camera.liveEnabled && camera.stack == .single ? 3 : 0) }
    @State private var confirmDiscard = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86) }
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var sideControls: Bool { verticalSizeClass == .compact }
    private func cameraControlRegion(_ geometry: GeometryProxy) -> CGRect {
        let bounds = CGRect(origin: .zero, size: geometry.size)
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            var region = bounds
            for division in geometry.reservedRegions(kind: .division) {
                let f = division.frame.intersection(region)
                guard !f.isNull, !f.isEmpty else { continue }
                if f.height >= f.width {
                    region = CGRect(x: f.maxX, y: region.minY, width: max(0, region.maxX - f.maxX), height: region.height)
                } else {
                    region = CGRect(x: region.minX, y: f.maxY, width: region.width, height: max(0, region.maxY - f.maxY))
                }
            }
            for occlusion in geometry.reservedRegions(kind: .occlusion, options: .includeInactive) {
                let f = occlusion.frame.insetBy(dx: -8, dy: -8).intersection(region)
                guard !f.isNull, !f.isEmpty else { continue }
                let candidates = [
                    CGRect(x: region.minX, y: region.minY, width: region.width, height: max(0, f.minY - region.minY)),
                    CGRect(x: region.minX, y: f.maxY, width: region.width, height: max(0, region.maxY - f.maxY)),
                    CGRect(x: region.minX, y: region.minY, width: max(0, f.minX - region.minX), height: region.height),
                    CGRect(x: f.maxX, y: region.minY, width: max(0, region.maxX - f.maxX), height: region.height)
                ]
                if let best = candidates.filter({ $0.width >= 88 && $0.height >= 88 }).max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    region = best
                }
            }
            return region
        }
#endif
        return bounds
    }
    private func refreshLiveLook() { camera.updateLiveLook(look, strength: strength, tone: tone, chroma: chroma) }
    private func captureDock(vertical: Bool) -> some View {
        AnyCameraStack(vertical: vertical) {
            if let image = camera.thumbnail {
                        Button {
                            cancelCountdown(); showOriginal = false; showPhoto = true
                        } label: {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).disabled(recordingActive || changing)
                            .accessibilityLabel("查看照片")
                            .modifier(PhotoOrigin(space: origin))
                    } else {
                        Button { showLibrary = true } label: { toolIcon("photo.on.rectangle") }.modifier(CameraTool())
                            .disabled(recordingActive || changing)
                            .accessibilityLabel("相册")
                    }
                    Spacer(minLength: 8)
                    Button { if dual { if videoMode { if camera.pendingMovie == nil { dualCapture.view?.toggleMovie(hevc: camera.hevc) } else { camera.message = "请先保存上一段录像" } } else if !camera.unsaved { dualCapture.view?.takePhoto() } else { camera.message = "请先处理上一张照片" } } else if videoMode { camera.toggleRecording() } else { triggerShutter() } } label: {
                        Circle().fill(videoMode ? Color.red : bodyStyle.accent).frame(width: 62, height: 62).overlay { if camera.recording || dualCapture.recording { RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 24, height: 24) } }.padding(5).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    }.buttonStyle(ShutterMotion()).disabled((dual ? !dualCapture.ready || dualCapture.busy : !camera.ready) || camera.busy || dualChanging).accessibilityLabel(videoMode ? ((camera.recording || dualCapture.recording) ? "停止录像" : "开始录像") : "拍照")
                    Spacer(minLength: 8)
                    Button {
                        if dual { dualCapture.view?.swapCameras() } else { camera.flip() }
                    } label: { toolIcon(dual ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath.camera") }
                        .modifier(CameraTool()).disabled(camera.busy || camera.switching || camera.recording || dualChanging || dualCapture.busy)
                        .accessibilityLabel(dual ? "交换双摄画面" : "切换摄像头")
                
        }.padding(.horizontal, vertical ? 0 : 18).padding(.vertical, vertical ? 12 : 4)
            .foregroundColor(.white).tint(.white)
            .background {
                if bodyStyle != .modern {
                    RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: bodyStyle == .digital ? [Color(white: 0.75), Color(white: 0.32)] : bodyStyle == .midnight ? [Color(red: 0.12, green: 0.20, blue: 0.33), .black] : [Color(white: 0.24), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
    }
    private var bodyPicker: some View {
            ScrollView {
                VStack(spacing: 12) {
                    Text("相机收藏").font(.title2.bold()).padding()
                    Toggle("构图网格", isOn: $grid)
                    Toggle("水平仪", isOn: $showLevel)
                    Toggle("实时亮度直方图", isOn: $showHistogram)
                    Toggle("拍照显影动画", isOn: $animatePrint)
                    Toggle("触觉反馈", isOn: $haptics)
                    Toggle("风格快门音效", isOn: $shutterEffects)
                    Button("重新查看新手教程") { showBodies = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tutorialPage = 0; showTutorial = true } }
                    ForEach(CameraBody.allCases, id: \.self) { item in
                        Button {
                            cancelCountdown()
                            withAnimation(motion) { camera.liveEnabled = false; bodyStyle = item; look = item.look; tone = 0; chroma = 0; strength = 1; selectedRatio = nil; showDial = false; showPro = false; showPalette = false; showColorFineTune = false }
                            showBodies = false
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "camera.fill").font(.system(size: 32)).foregroundColor(item.accent).frame(width: 64, height: 64).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                                VStack(alignment: .leading) { Text(LocalizedStringKey(item.rawValue)).font(.headline.monospaced()); Text(LocalizedStringKey(item.title)).font(.subheadline) }
                                Spacer()
                                if bodyStyle == item { Image(systemName: "checkmark.circle.fill") }
                            }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                        }.buttonStyle(.plain)
                    }
                }.padding(16).frame(maxWidth: 560)
            }.modifier(SoftCameraEdges())
    }

    private var photoSheet: some View {
            VStack {
                HStack {
                    Button("关闭") { showPhoto = false }
                    if camera.canEdit {
                        Button("编辑") { editing = true }
                    }
                    Spacer()
                    Button(showOriginal ? "查看成片" : "查看原图") { withAnimation(motion) { showOriginal.toggle() } }
                }.padding()
                if let data = showOriginal ? camera.original : camera.photo, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
                }
                if showPhotoInfo {
                    VStack(alignment:.leading,spacing:8) {
                        Text(camera.shotDate.formatted(date:.long,time:.shortened)).font(.headline)
                        Text(camera.shotModel)
                        if let exif = camera.shotProperties[kCGImagePropertyExifDictionary as String] as? [String:Any] {
                            Text([exif[kCGImagePropertyExifLensModel as String].map{String(describing:$0)},exif[kCGImagePropertyExifFNumber as String].map{"ƒ/"+String(describing:$0)},exif[kCGImagePropertyExifExposureTime as String].map{String(describing:$0)+" s"},exif[kCGImagePropertyExifISOSpeedRatings as String].map{"ISO "+String(describing:$0)}].compactMap{$0}.joined(separator:" · ")).font(.caption)
                        }
                        if let data = camera.photo, let source = CGImageSourceCreateWithData(data as CFData,nil), let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] {
                            Text("\(props[kCGImagePropertyPixelWidth as String] as? Int ?? 0) × \(props[kCGImagePropertyPixelHeight as String] as? Int ?? 0) · \(ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file))").font(.caption)
                        }
                        if let exif = camera.shotProperties[kCGImagePropertyExifDictionary as String] as? [String:Any], let focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] { Text("等效焦距 \(String(describing:focal)) mm").font(.caption) }
                        if let l = camera.shotLocation {
                            PhotoLocationCard(location:l)
                            if camera.unsaved { Button("移除拍摄位置",role:.destructive) { camera.removeShotLocation() } }
                        }
                        else { Text("无拍摄位置").foregroundColor(.secondary) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding()
                }
                HStack {
                    Button("删除", role: .destructive) { confirmDiscard = true }.disabled(camera.busy)
                    Spacer()
                    Button { showPhotoInfo.toggle() } label: { Image(systemName:"info.circle") }
                    Button("影像手账") { showJournal = true }.disabled(camera.photo == nil || camera.busy)
                    Button("保存到相册") { camera.save() }.disabled(camera.busy || !camera.unsaved)
                }.padding()
            }.sheet(isPresented: $editing) {
                if let data = camera.editSource {
                    DevelopView(original: data, recipe: camera.recipe) { settings in
                        showOriginal = false
                        camera.develop(settings)
                    }
                }
            }.confirmationDialog("放弃这张照片？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("删除照片", role: .destructive) { guard !camera.busy else { return }; camera.discard(); showPhoto = false }
                Button("取消", role: .cancel) {}
            }.sheet(isPresented: $showJournal) {
                if let data = camera.photo, let image = UIImage(data: data) {
                    JournalEditor(photo: image, captureDate: camera.shotDate, captureLocation: camera.shotLocation)
                }
            }
    }

    private func changeMode(_ video: Bool) {
        guard videoMode != video else { return }
        guard !camera.recording, !camera.busy, !camera.switching, !dualCapture.busy, !dualCapture.recording, !dualChanging else { camera.message = "相机正在处理，请稍后切换模式"; return }
        guard !video || dual || camera.movieAvailable else { camera.message = "当前相机不支持录像"; return }
        cancelCountdown()
        withAnimation(motion) { videoMode = video; showPalette = false; showColorFineTune = false; showDial = false; showPro = false }
        if video { camera.liveEnabled = false } else { camera.setTorch(false) }
        if !dual { camera.setVideoMode(video, quality: camera.videoQuality) }
        Feedback.selection()
    }
    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach([false, true], id: \.self) { video in
                Button { changeMode(video) } label: {
                    Text(LocalizedStringKey(video ? "录像" : "照片"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(videoMode == video ? .yellow : .white)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(videoMode == video ? .isSelected : [])
                .disabled(video && !camera.movieAvailable && !dual)
            }
            Button {
                cancelCountdown()
                withAnimation(motion) {
                    showPro = false
                    showPalette = false
                    showColorFineTune = false
                    showDial = false
                }
                showBlankJournal = true
            } label: {
                Text("手帐")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开影像手帐")
        }
        .disabled(recordingActive || dualCapture.busy || camera.busy || dualChanging || changing)
    }

    private var lookPalette: some View {
                VStack(spacing: 6) {
                    HStack {
                        Text(LocalizedStringKey(look.rawValue)).font(.subheadline.weight(.semibold))
                        Spacer()
                        Button { withAnimation(motion) { showColorFineTune.toggle() } } label: { Image(systemName:"slider.horizontal.3").frame(minWidth:44,minHeight:44) }.accessibilityLabel("精细调色")
                        Button { withAnimation(motion) { showPalette = false; showColorFineTune = false } } label: { Image(systemName:"xmark").frame(minWidth:44,minHeight:44) }.accessibilityLabel("收起摄影风格")
                    }.padding(.horizontal,8)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["全部", "收藏", "胶片", "数码", "人像", "电影", "风景"], id: \.self) { category in
                                Button { withAnimation(motion) { lookCategory = category } } label: {
                                    Text(LocalizedStringKey(category)).font(.caption.weight(lookCategory == category ? .semibold : .regular))
                                        .padding(.horizontal, 10).frame(minHeight: 44)
                                        .background(lookCategory == category ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            if visibleLooks.isEmpty { Text("长按风格即可收藏").font(.caption).padding(12) }
                            ForEach(visibleLooks, id: \.self) { item in
                                Button { withAnimation(motion) { look = item } } label: {
                                    HStack(spacing: 5) {
                                        Text(LocalizedStringKey(item.rawValue)).font(.subheadline.weight(look == item ? .bold : .regular))
                                        if favoriteSet.contains(item.rawValue) { Image(systemName: "star.fill").font(.caption2) }
                                    }.frame(minHeight: 44)
                                }.modifier(CameraButton())
                                .contextMenu {
                                    Button { toggleFavorite(item) } label: {
                                        Label(favoriteSet.contains(item.rawValue) ? "取消收藏" : "收藏风格", systemImage: "star")
                                    }
                                }
                            }
                        }.padding(4)
                    }
                }.fixedSize(horizontal: false, vertical: true).padding(8).modifier(PaletteSurface())
                    .transition(reduceMotion ? .opacity : .scale(scale:0.96,anchor:.bottom).combined(with:.opacity))
    }

    private var zoomStops: some View {
                let nearest = LensZoom.nearest(camera.zoom, stops: camera.stops)
                return HStack(spacing: 0) {
                    ForEach(camera.stops, id: \.self) { mark in
                        Button { camera.setZoom(mark, animated: true) } label: {
                            let active = nearest == mark
                            let number = active ? camera.zoom : mark
                            Text(Double(number).formatted(.number.precision(.fractionLength(0...1))) + "×")
                                .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundColor(active ? .yellow : .white)
                                .frame(width: 44, height: 44)
                                .background { if active { Circle().fill(.black.opacity(0.42)).padding(4) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(Double(mark).formatted(.number.precision(.fractionLength(0...1))) + "×")
                        .accessibilityAddTraits(nearest == mark ? .isSelected : [])
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                            withAnimation(motion) { showPro = false; showPalette = false; showDial = true }
                        })
                    }
                    Button { withAnimation(motion) { showPro = false; showPalette = false; showDial.toggle() } } label: {
                        Image(systemName: showDial ? "xmark" : "dial.min").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("变焦刻度盘")
                }.padding(.horizontal, 2).modifier(FloatingSurface())
    }

    private var zoomDial: some View {
        GeometryReader { geo in
            let center = geo.size.width / 2
            let spacing: CGFloat = 150
            let lower = max(0.01, camera.minZoom)
            let upper = max(lower, camera.maxZoom)
            let current = max(lower, camera.zoom)
            ZStack(alignment: .topLeading) {
                Path { p in
                    for i in 0...240 {
                        let value = lower * exp(CGFloat(i) * 0.035)
                        if value <= upper {
                            let x = center + spacing * log(value / current)
                            if x >= 0 && x <= geo.size.width {
                                p.move(to: CGPoint(x: x, y: 28))
                                p.addLine(to: CGPoint(x: x, y: i % 5 == 0 ? 44 : 37))
                            }
                        }
                    }
                }.stroke(.white.opacity(0.65), lineWidth: 1)
                ForEach(camera.stops, id: \.self) { mark in
                    let x = center + spacing * log(max(lower, mark) / current)
                    if x > 20 && x < geo.size.width - 20 {
                        Text(String(format: "%.1f×", Double(mark)))
                            .font(.caption2.monospacedDigit()).position(x: x, y: 56)
                    }
                }
                Rectangle().fill(.yellow).frame(width: 2, height: 20).position(x: center, y: 35)
                Text(String(format: "%.1f×", Double(current))).font(.headline.monospacedDigit())
                    .position(x: center, y: 12)
            }.clipped()
        }.frame(height: 72)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            if dragStart == nil { dragStart = camera.zoom }
            camera.setZoom((dragStart ?? camera.zoom) * exp(-v.translation.width / 150), animated: false)
        }.onEnded { _ in dragStart = nil })
        .accessibilityAdjustableAction { direction in
            camera.setZoom(camera.zoom * (direction == .increment ? 1.1 : 1 / 1.1), animated: true)
        }
    }

    private func leaveDual() {
        guard dual, !dualChanging else { return }
        dualChanging = true
        let resume = {
            withAnimation(motion) { dual = false }
            guard dualChanging else { return }
            dualChanging = false
            if scenePhase == .active && !browsing { camera.start() }
            camera.setVideoMode(videoMode, quality: camera.videoQuality)
        }
        if let view = dualCapture.view { view.stop(completion: resume) }
        else { resume() }
    }
    private func toolIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
    }
    private var recordingActive: Bool { camera.recording || dualCapture.recording }
    private var changing: Bool { camera.busy || camera.switching || dualCapture.busy || dualChanging }

    private var shootingMenu: some View {
                    Menu {
                        if !videoMode && !dual {
                            if !camera.liveEnabled && camera.stack == .single {
                                Toggle("三张连拍并存入相册", isOn: $burst)
                            }
                            if camera.canBracket && !camera.liveEnabled {
                                Picker("多帧拍摄", selection: $camera.stack) {
                                    ForEach(CaptureStack.allCases, id: \.self) { mode in Text(LocalizedStringKey(mode.rawValue)).tag(mode) }
                                }
                            }
                            Menu("定时拍摄") { ForEach([0, 3, 10], id: \.self) { seconds in Button { timerSeconds = seconds } label: { if timerSeconds == seconds { Label(seconds == 0 ? "关闭" : "\(seconds) 秒", systemImage: "checkmark") } else { Text(seconds == 0 ? "关闭" : "\(seconds) 秒") } } } }.disabled(countdown > 0)
                            if !camera.liveEnabled { Menu("拍摄比例") {
                                Button("相机默认") { selectedRatio = nil }
                                Button("1:1") { selectedRatio = 1 }
                                Button("4:3") { selectedRatio = 3.0 / 4.0 }
                                Button("3:2") { selectedRatio = 2.0 / 3.0 }
                                Button("16:9") { selectedRatio = 9.0 / 16.0 }
                                Button("XPan · 65:24") { selectedRatio = 24.0 / 65.0 }
                            } }
                        } else if videoMode {
                            if camera.dataVideo || dual { Toggle("HEVC · 关闭时使用 H.264", isOn: $camera.hevc) }
                            if !dual {
                            Menu("帧率") {
                                Button("自动") { camera.setFrameRate(0) }
                                ForEach(camera.frameRates, id: \.self) { rate in
                                    Button { camera.setFrameRate(rate) } label: {
                                        if camera.frameRate == rate { Label("\(rate) fps", systemImage: "checkmark") }
                                        else { Text("\(rate) fps") }
                                    }
                                }
                            }
                            Menu("录像分辨率") { ForEach(camera.videoPresets, id: \.self) { quality in Button { camera.setVideoMode(true, quality: quality) } label: { if camera.videoQuality == quality { Label(quality, systemImage: "checkmark") } else { Text(quality) } } } }
                            }
                        }
                        if subjectAvailable && !dual && camera.dataVideo {
                            Toggle("外屏取景", isOn: $subjectEnabled)
                        }
                        Button("相册") { showLibrary = true }
                        Button("影像手账") { showJournalLibrary = true }
                        Toggle("记录拍摄位置", isOn: $locationEnabled)
                        if !dual {
                            Toggle("构图网格", isOn: $grid)
                            Toggle("水平仪", isOn: $showLevel)
                            Toggle("亮度直方图", isOn: $showHistogram)
                        }
                        Toggle("拍照显影动画", isOn: $animatePrint)
                        Toggle("触觉反馈", isOn: $haptics)
                    Toggle("风格快门音效", isOn: $shutterEffects)
                    } label: { toolIcon("ellipsis") }
                        .modifier(CameraMenuStyle()).modifier(CameraTool()).accessibilityLabel("拍摄设置")
                        .disabled(recordingActive || changing)
    }

    private func toggleDual() {
        guard !dualChanging, !camera.switching, !camera.busy, !camera.recording, !dualCapture.recording, !dualCapture.busy else { return }
        if dual { leaveDual() }
        else {
            dualChanging = true
            camera.message = ""; camera.liveEnabled = false; cancelCountdown()
            withAnimation(motion) { showPro = false; showPalette = false; showDial = false }
            camera.stop {
                guard dualChanging else { return }
                dualChanging = false
                if scenePhase == .active { withAnimation(motion) { dual = true } }
            }
        }
    }

    private var topControls: some View {
        HStack(spacing: 8) {
            if !dual {
                Button { showBodies = true } label: {
                    Text(bodyStyle.rawValue).font(.system(size: 14, weight: .semibold, design: .rounded))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.modifier(CameraTool()).accessibilityLabel("选择相机").disabled(recordingActive || changing || dual)
            }
            if dual {
                Text("双摄").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 44)
                    .modifier(FloatingSurface())
            } else if videoMode && camera.activeDevice?.hasTorch == true {
                Button { camera.setTorch(!camera.torch) } label: { toolIcon(camera.torch ? "flashlight.on.fill" : "flashlight.off.fill") }
                    .modifier(CameraTool(selected: camera.torch)).accessibilityLabel("补光灯")
            } else if !videoMode && camera.flashAvailable && camera.stack == .single {
                Button { camera.flash.toggle() } label: { toolIcon(camera.flash ? "bolt.fill" : "bolt.slash") }
                    .modifier(CameraTool(selected: camera.flash)).accessibilityLabel("闪光灯")
            }
            Spacer(minLength: 0)
            if camera.liveAvailable && !dual && !videoMode {
                Button {
                    camera.liveEnabled.toggle()
                    if camera.liveEnabled {
                        burst = false; camera.stack = .single; showPalette = false
                        look = .natural; tone = 0; chroma = 0; selectedRatio = nil
                    }
                } label: { toolIcon(camera.liveEnabled ? "livephoto" : "livephoto.slash") }
                    .modifier(CameraTool(selected: camera.liveEnabled)).accessibilityLabel("实况照片").disabled(changing)
            }
            if AVCaptureMultiCamSession.isMultiCamSupported && !recordingActive {
                Button(action: toggleDual) { toolIcon(dual ? "xmark" : "rectangle.on.rectangle") }
                    .modifier(CameraTool(selected: dual)).accessibilityLabel(dual ? "关闭双摄预览" : "开启双摄预览")
                    .disabled(changing || (!dual && !camera.ready))
            }
            if dualCapture.recording || (camera.recording && camera.dataVideo) {
                let paused = dual ? dualCapture.paused : camera.paused
                Button {
                    if dual { dualCapture.view?.pause() } else { camera.pauseMovie() }
                } label: { toolIcon(paused ? "play.fill" : "pause.fill") }
                    .modifier(CameraTool(selected: paused)).accessibilityLabel(paused ? "继续录像" : "暂停录像")
            } else {
                shootingMenu
            }
        }.modifier(CameraGlassGroup()).padding(.top, 6)
    }

    private var modeBar: some View {
        HStack(spacing: 4) {
            if dual {
                Button { splitDual.toggle() } label: { toolIcon(splitDual ? "rectangle.inset.filled" : "rectangle.split.2x1") }
                    .modifier(CameraTool(selected: splitDual)).accessibilityLabel("双摄并排")
            } else {
                Button {
                    withAnimation(motion) { showPalette = false; showDial = false; showPro.toggle() }
                } label: { toolIcon(showPro ? "xmark" : "slider.horizontal.3") }
                    .modifier(CameraTool(selected: showPro)).accessibilityLabel("专业参数").disabled(dual || dualChanging)
            }
            Spacer(minLength: 0)
            modePicker
            Spacer(minLength: 0)
            Button {
                withAnimation(motion) { showPro = false; showDial = false; showPalette.toggle(); showColorFineTune = false }
            } label: { toolIcon(showPalette ? "xmark" : "camera.filters") }
                .modifier(CameraTool(selected: showPalette || look != .natural)).accessibilityLabel("摄影风格")
                .disabled(dualChanging || (!dual && !camera.dataVideo) || camera.liveEnabled)
        }.padding(.horizontal, 18)
    }

    @ViewBuilder private var draftActions: some View {
        if camera.unsaved || camera.pendingMovie != nil {
            HStack {
                if camera.unsaved {
                    Button { camera.save() } label: { Label("保存到相册", systemImage: "square.and.arrow.down") }
                }
                if camera.pendingMovie != nil {
                    Button { reviewMovie = true } label: { Label("查看录像", systemImage: "play.rectangle") }
                }
            }.font(.subheadline.weight(.semibold)).modifier(CameraButton()).disabled(changing || recordingActive)
        }
    }

    @ViewBuilder private var captureStatus: some View {
                if dualChanging {
                    ProgressView("正在切换摄像头…").tint(.white).padding(12).modifier(FloatingSurface())
                }
                if camera.locked && !dual {
                    Button("AE/AF 锁定 · 解除") { camera.resetPro() }.modifier(CameraButton())
                } else if !camera.manualExposure && camera.exposureBias != 0 && !dual {
                    Button(String(format: "EV %+.1f", camera.exposureBias)) { camera.applyBias(0) }.modifier(CameraButton())
                }
                if !camera.message.isEmpty {
                    HStack {
                        Text(LocalizedStringKey(camera.message)).font(.subheadline)
                        if camera.message.contains("允许") || camera.message.contains("麦克风") || camera.message.contains("权限") {
                            Button("设置") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                        }
                        if !camera.ready && !dual && !dualChanging { Button("重试") { camera.start() } }
                        Button { camera.message = "" } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("关闭提示")
                    }.padding(.leading,12).modifier(FloatingSurface())
                }
    }
    private var controlOverlay: some View {
            GeometryReader { geometry in
                let region = cameraControlRegion(geometry)
                ZStack {
            VStack(spacing: 6) {
                topControls
                if burst && camera.stack == .single && !camera.liveEnabled && !videoMode && !dual {
                    Button("连拍 ×3 · 自动保存") { burst = false }.modifier(CameraButton()).disabled(camera.busy)
                }
                if camera.stack != .single && !videoMode && !dual {
                    Button(camera.stack.rawValue + " ×3  ·  关闭") { camera.stack = .single }.modifier(CameraButton()).disabled(camera.busy)
                }
                if showHistogram && !dual {
                    HStack(spacing: 1) {
                        ForEach(Array(camera.histogram.enumerated()), id: \.offset) { item in
                            Rectangle().fill(.white.opacity(0.85)).frame(width: 3, height: max(1, item.element * 44))
                        }
                    }.frame(height: 48, alignment: .bottom).padding(8).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("实时亮度直方图")
                }
                Spacer(minLength: 0).frame(maxWidth: .infinity)
                    .overlay {
                        if dual { DualInput(bridge: dualCapture) }
                        else { ViewfinderInput(camera: camera, changeMode: changeMode) }
                    }
                captureStatus
                draftActions
                if showDial {
                zoomDial
                }
                if !dual && !showDial && !showPro && !showPalette && camera.maxZoom > camera.minZoom { zoomStops }
                if showPro {
                    FinneraProPanel(camera: camera, compact: sideControls, close: { withAnimation(motion) { showPro = false } })
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }
                if showPalette && showColorFineTune {
                    Button("返回风格") { withAnimation(motion) { showColorFineTune = false } }.modifier(CameraButton())
                    FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: sideControls)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }
                if showPalette && !camera.liveEnabled && !showColorFineTune {
                lookPalette
                }
                modeBar
                if !sideControls { captureDock(vertical: false) }
            }.padding(.horizontal, 12).padding(.bottom, 12).padding(.trailing, sideControls ? 100 : 0)
            if sideControls { HStack { Spacer(); captureDock(vertical: true).frame(width: 88).padding(8) }.transition(.opacity) }
                }.foregroundColor(.white).tint(.white).frame(width: region.width, height: region.height)
                 .position(x: region.midX, y: region.midY)
            }
    }
    private var viewfinder: some View {
        GeometryReader { proxy in
            let size = Framing.fit(proxy.size, ratio: dual ? nil : (videoMode ? 9.0 / 16.0 : effectiveRatio))
            ZStack {
                CameraPreview(session: camera.session, onFocus: camera.focusAt, device: camera.activeDevice, onRotation: camera.updateCaptureAngle, onPreviewRotation: camera.updatePreviewAngle, controls: camera)
                    .allowsHitTesting(false)
                if !dual, let frame = camera.filteredFrame {
                    GeometryReader { geo in
                        Image(decorative: frame, scale: 1).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                    }.allowsHitTesting(false)
                }
                if let point = camera.marker, !dual {
                    RoundedRectangle(cornerRadius: 8).stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 58, height: 58).position(point).allowsHitTesting(false)
                }
                if grid && !dual {
                    GeometryReader { geo in
                        Path { p in
                            for i in 1...2 {
                                let x = geo.size.width * CGFloat(i) / 3
                                let y = geo.size.height * CGFloat(i) / 3
                                p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                        }.stroke(.white.opacity(0.35), lineWidth: 0.5)
                    }.allowsHitTesting(false).transition(.opacity)
                }
            }.frame(width: size.width, height: size.height).clipped()
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }.ignoresSafeArea()
    }
    private var captureSurface: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !dual { viewfinder }
            if dual { DualPreview(bridge: dualCapture, grade: Recipe(look: look, strength: strength, tone: tone, chroma: chroma), split: splitDual, onPhoto: { data in
                camera.shutterFeedback(ShutterSound.Cue.select(Recipe(look: look, strength: strength)))
                camera.acceptDualPhoto(data)
            }, onMovie: camera.acceptDualMovie, onError: { camera.message = $0 }, onFailure: {
                if !dualChanging { leaveDual() }
            }).ignoresSafeArea().allowsHitTesting(false).transition(.opacity) }
            if animatePrint && !videoMode && scenePhase == .active, let print = camera.development {
                DevelopmentPreview(frame: print) {
                    if camera.development?.id == print.id { camera.cancelDevelopment() }
                }.id(print.id)
            }
            ShutterCurtain(pulse: camera.shutterPulse)
            if let framingRatio = effectiveRatio, !dual { FinneraFramingOverlay(ratio: framingRatio, style: bodyStyle).ignoresSafeArea() }
            if let start = recordingStarted, camera.recording || dualCapture.recording { FinneraRecordingBadge(start: start, elapsed: dualCapture.recording ? dualCapture.elapsed : camera.dataVideo ? camera.movieSeconds : nil) }
            if countdown > 0 { Text("\(countdown)").font(.system(size: 84, weight: .semibold, design: .rounded)).foregroundColor(.white).shadow(radius: 8).allowsHitTesting(false) }
            if showLevel && level.available && !dual {
                ZStack {
                    Capsule().fill(.white.opacity(0.6)).frame(width: 92, height: 2)
                    Capsule().fill(abs(level.angle) < 1.5 ? Color.green : Color.white).frame(width: 58, height: 3).rotationEffect(.degrees(level.angle))
                }.allowsHitTesting(false).accessibilityLabel("水平仪")
            }
        }
    }
    private var retroCamera: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let metal: Color = bodyStyle == .digital ? Color(white: 0.62) : bodyStyle == .midnight ? Color(red: 0.14, green: 0.22, blue: 0.35) : bodyStyle == .analog ? Color(white: 0.20) : Color(red: 0.34, green: 0.23, blue: 0.29)
            let bezel: CGFloat = 16
            AnyCameraStack(vertical: !landscape) {
                VStack(spacing: 8) {
                    HStack {
                        Text(bodyStyle.rawValue).font(.headline.monospaced()).tracking(2)
                        Circle().fill(recordingActive ? Color.red : bodyStyle.accent).frame(width: 7, height: 7).accessibilityHidden(true)
                        Spacer()
                        Button { showBodies = true } label: { Image(systemName: "camera.aperture").frame(width: 44, height: 44) }
                            .disabled(recordingActive || changing)
                    }
                    ZStack {
                        captureSurface
                        ViewfinderInput(camera: camera, changeMode: changeMode)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: bezel - 6, style: .continuous))
                    .padding(6)
                    .background(.black, in: RoundedRectangle(cornerRadius: bezel, style: .continuous))
                    .layoutPriority(1)
                    HStack {
                        Text(bodyStyle.title).font(.caption.monospaced())
                        Spacer()
                        Text(recordingActive ? "REC" : videoMode ? "VIDEO" : "PHOTO").font(.caption.monospaced()).foregroundStyle(recordingActive ? Color.red : Color.white)
                    }
                }
                VStack(spacing: 8) {
                    captureStatus
                    draftActions
                    if showPalette {
                        if showColorFineTune {
                            Button("返回风格") { showColorFineTune = false }
                            FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: true)
                        } else { lookPalette }
                    }
                    if showPro { FinneraProPanel(camera: camera, compact: true, close: { showPro = false }) }
                    HStack(spacing: 12) {
                        Button { withAnimation(motion) { showPalette = false; showColorFineTune = false; showPro.toggle() } } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                            .accessibilityLabel("专业参数").disabled(recordingActive || changing)
                        Button { camera.setZoom(max(camera.minZoom, camera.zoom / 1.25), animated: true) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44) }.accessibilityLabel("缩小").disabled(camera.zoom <= camera.minZoom || changing)
                        Button { camera.setZoom(min(camera.maxZoom, camera.zoom * 1.25), animated: true) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44) }.accessibilityLabel("放大").disabled(camera.zoom >= camera.maxZoom || changing)
                        Button { withAnimation(motion) { showPro = false; showPalette.toggle(); showColorFineTune = false } } label: { Image(systemName: "camera.filters").frame(width: 44, height: 44) }
                            .accessibilityLabel("摄影风格").disabled(camera.liveEnabled || !camera.dataVideo || changing)
                    }.buttonStyle(.bordered).buttonBorderShape(.circle)
                    Text(String(format: "%.1f×", Double(camera.zoom))).font(.caption.monospacedDigit()).accessibilityLabel("当前变焦倍率")
                    modePicker
                    captureDock(vertical: false)
                }.frame(maxWidth: landscape ? 300 : .infinity)
            }
            .padding(16)
            .background(LinearGradient(colors: [metal, metal.opacity(0.65), .black], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .padding(8)
            .foregroundColor(.white)
        }.background(Color.black.ignoresSafeArea())
    }
    private var nativeCameraLayout: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topControls.padding(.horizontal, 12).padding(.bottom, 8)
                ZStack(alignment: .bottom) {
                    captureSurface
                    ViewfinderInput(camera: camera, changeMode: changeMode)
                    VStack(spacing: 4) {
                        captureStatus
                        draftActions
                        if !showPro && !showPalette && camera.maxZoom > camera.minZoom {
                            if showDial { zoomDial } else { zoomStops }
                        }
                    }.padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)
                .frame(height: min(geo.size.width / (videoMode ? 9.0 / 16.0 : (effectiveRatio ?? 3.0 / 4.0)), max(100, geo.size.height - 220)))
                .clipped()
                Spacer(minLength: 0)
                if showPro {
                    FinneraProPanel(camera: camera, compact: true, close: { showPro = false })
                } else if showPalette {
                    if showColorFineTune {
                        Button("返回风格") { showColorFineTune = false }
                        FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: true)
                    } else { lookPalette }
                }
                HStack {
                    Button { withAnimation(motion) { showPro.toggle(); showPalette = false } } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 48, height: 48)
                    }.buttonStyle(.plain).accessibilityLabel("专业参数")
                    Spacer()
                    Button {
                        if videoMode { camera.toggleRecording() } else { triggerShutter() }
                    } label: {
                        Circle().fill(videoMode ? Color.red : Color.white)
                            .frame(width: 66, height: 66)
                            .overlay { if camera.recording { RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 24, height: 24) } }
                            .padding(5).overlay(Circle().strokeBorder(.gray, lineWidth: 2))
                    }.buttonStyle(ShutterMotion()).disabled(!camera.ready || camera.busy || camera.switching)
                    .accessibilityLabel(videoMode ? "录像" : "拍照")
                    Spacer()
                    Button { withAnimation(motion) { showPro = false; showPalette.toggle(); showColorFineTune = false } } label: {
                        Image(systemName: "circle.grid.3x3.fill").frame(width: 48, height: 48)
                    }.buttonStyle(.plain).accessibilityLabel("摄影风格").disabled(camera.liveEnabled || !camera.dataVideo)
                }.padding(.horizontal, 24).padding(.vertical, 8)
                HStack(spacing: 8) {
                    Button {
                        if camera.thumbnail != nil { showOriginal = false; showPhoto = true } else { showLibrary = true }
                    } label: {
                        if let image = camera.thumbnail {
                            Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(Circle())
                        } else { Image(systemName: "photo").frame(width: 44, height: 44) }
                    }.buttonStyle(.plain).disabled(recordingActive || changing)
                    Spacer(minLength: 0)
                    modePicker.padding(.horizontal, 8).background(.white.opacity(0.08), in: Capsule())
                    Spacer(minLength: 0)
                    Button { camera.flip() } label: { Image(systemName: "arrow.triangle.2.circlepath").frame(width: 44, height: 44) }
                        .buttonStyle(.plain).disabled(recordingActive || changing).accessibilityLabel("切换摄像头")
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }.foregroundColor(.white)
        }.background(Color.black.ignoresSafeArea())
    }
    @ViewBuilder private var cameraLayers: some View {
        if bodyStyle != .modern && !dual { retroCamera } else if !dual && !sideControls { nativeCameraLayout } else {
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            ArrangementView {
                controlOverlay
            } secondary: {
                captureSurface
            }
            .arrangementViewStyle(.overlay)
            .sceneAccessory {
                CameraCaptureAccessory(isEnabled: $subjectEnabled) {
                    SubjectPreview(camera: camera, ratio: videoMode ? 9.0 / 16.0 : effectiveRatio, countdown: countdown)
                }
                .onAvailabilityChange { available in
                    subjectAvailable = available
                    if !available { subjectEnabled = false }
                }
            }
            .onChange(of: subjectEnabled) { camera.setSubjectPreview($0) }
            .onChange(of: camera.ready) { if !$0 { subjectEnabled = false } }
            .onChange(of: scenePhase) { if $0 != .active { subjectEnabled = false } }
            .onDisappear { subjectEnabled = false; camera.setSubjectPreview(false) }
        } else {
            captureSurface.overlay { controlOverlay }
        }
#else
        captureSurface.overlay { controlOverlay }
#endif
        }
    }
    private var presentedCamera: some View {
        cameraLayers
            .sheet(isPresented: $showJournalLibrary) { JournalLibrary() }
            .fullScreenCover(isPresented: $showBlankJournal) {
                JournalEditor(photo: UIGraphicsImageRenderer(size: CGSize(width: 3, height: 4)).image { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 3, height: 4))
                }, captureDate: Date(), captureLocation: nil, startsBlank: true, appPhoto: camera.unsaved ? camera.photo.flatMap { UIImage(data: $0) } : nil)
            }
            .sheet(isPresented: $reviewMovie) {
                if let url = camera.pendingMovie { MovieDraftView(camera: camera, url: url) }
            }
            .sheet(isPresented: $showLibrary) { MediaLibrary() }
            .sheet(isPresented: $showPhoto) { photoSheet.modifier(PhotoDestination(space: origin)) }
            .sheet(isPresented: $showBodies) { bodyPicker }
            .fullScreenCover(isPresented: $showTutorial, onDismiss: tutorialDismissed) { tutorialContent }
    }
    private var tutorialContent: some View {
        FinneraTutorial(page: $tutorialPage, camera: camera, finish: {
            tutorialDone = true
            showTutorial = false
        }, selectedLook: look, selectedStrength: strength, selectedTone: tone, selectedChroma: chroma)
    }
    private func tutorialDismissed() {
        tutorialDone = true
        if scenePhase == .active && !dual { camera.start() }
    }
    private var browsing: Bool { showLibrary || showJournalLibrary || showBlankJournal || reviewMovie || showPhoto }
    private var monitoredCamera: some View {
        presentedCamera
            .onChange(of: browsing) { visible in
                cancelCountdown()
                if dual { dualCapture.view?.setBrowsing(visible); return }
                if visible { camera.stop() }
                else if scenePhase == .active && !dual { camera.start() }
            }
            .onChange(of: locationEnabled) { camera.captureLocation.enable($0) }
            .onChange(of: animatePrint) { if !$0 { camera.cancelDevelopment() } }
            .onChange(of: videoMode) { _ in camera.cancelDevelopment() }
            .onChange(of: showHistogram) { camera.setHistogramEnabled($0) }
            .onChange(of: showLevel) { enabled in
                if enabled && scenePhase == .active { level.start() } else { level.stop() }
            }
            .onChange(of: camera.switching) { active in
                if active { showDial = false }
                if !active && videoMode && !dual { camera.setVideoMode(true, quality: camera.videoQuality) }
            }
            .onChange(of: camera.recording) { active in recordingStarted = active ? Date() : nil }
            .onChange(of: dualCapture.recording) { active in recordingStarted = active ? Date() : nil }
    }
    private var colorMonitoredCamera: some View {
        monitoredCamera
            .onChange(of: camera.stack) { mode in
                if mode != .single { burst = false; camera.flash = false; camera.manualExposure = false; camera.applyExposure() }
            }
            .onChange(of: camera.monitoring) { _ in refreshLiveLook() }
            .onChange(of: camera.portrait) { _ in refreshLiveLook() }
            .onChange(of: camera.liveEnabled) { _ in refreshLiveLook() }
            .onChange(of: look) { _ in refreshLiveLook() }
            .onChange(of: strength) { _ in refreshLiveLook() }
            .onChange(of: tone) { _ in refreshLiveLook() }
            .onChange(of: chroma) { _ in refreshLiveLook() }
    }
    var body: some View {
        colorMonitoredCamera
            .animation(motion, value: bodyStyle)
            .animation(motion, value: grid)
            .preferredColorScheme(.dark)
            .onAppear {
                if showLevel { level.start() }
                if !tutorialDone { showTutorial = true } else { camera.start() }
            }
            .onDisappear { level.stop(); cancelCountdown(); camera.stop() }
            .onChange(of: scenePhase) { phase in
                if phase == .background { level.stop(); cancelCountdown(); camera.stop(); dual = false; dualChanging = false }
                else if phase == .active {
                    if showLevel { level.start() }
                    if tutorialDone && !showTutorial && !browsing && !dual && !dualChanging { camera.start() }
                }
            }
    }
}
private struct CameraGlassGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) { content }
        } else { content }
    }
}
struct CameraButton: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.regular)
        } else {
            content.padding(10).background(.regularMaterial, in: Capsule()).buttonStyle(.plain)
        }
    }
}
struct FloatingSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.glassEffect(.regular, in: Capsule()) }
        else { content.background(.regularMaterial, in: Capsule()) }
    }
}

struct SoftCameraEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom]) }
        else { content }
    }
}

struct PaletteSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28)) }
        else { content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28)) }
    }
}
struct ShutterMotion: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.91 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct AnyCameraStack<Content: View>: View {
    let vertical: Bool
    let content: Content
    init(vertical: Bool, @ViewBuilder content: () -> Content) { self.vertical = vertical; self.content = content() }
    var body: some View {
        if vertical { VStack(spacing: 8) { content } }
        else { HStack(spacing: 8) { content } }
    }
}

private struct PhotoLocationCard: View {
    let location: CLLocation
    @State private var region = MKCoordinateRegion()
    @State private var place = ""
    private struct Pin: Identifiable { let id = UUID(); let coordinate: CLLocationCoordinate2D }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Map(coordinateRegion:$region,interactionModes:[.pan,.zoom],annotationItems:[Pin(coordinate:location.coordinate)]) { pin in MapMarker(coordinate:pin.coordinate) }
                .frame(height:140).clipShape(RoundedRectangle(cornerRadius:16))
            Text(place.isEmpty ? String(format:"%.5f, %.5f",location.coordinate.latitude,location.coordinate.longitude) : place).font(.caption)
        }.task(id: "\(location.coordinate.latitude),\(location.coordinate.longitude)") {
            region = MKCoordinateRegion(center:location.coordinate,span:MKCoordinateSpan(latitudeDelta:0.012,longitudeDelta:0.012))
            place = ""
            if let marks = try? await CLGeocoder().reverseGeocodeLocation(location), let mark = marks.first {
                place = [mark.name,mark.locality,mark.administrativeArea,mark.country].compactMap{$0}.joined(separator:" · ")
            }
        }
    }
}

private struct FinneraTutorial: View {
    @Binding var page: Int
    @ObservedObject var camera: Camera
    @State private var practiceCamera = false
    @State private var originalZoom: CGFloat = 1
    @State private var originalBias: Float = 0
    @State private var originalLook: Look = .natural
    @State private var sampleFrame: UIImage?
    @State private var practiceDual = false
    @StateObject private var practiceBridge = DualCaptureBridge()
    @State private var practiceCanvas = PKCanvasView()
    @State private var insetOffset = CGSize.zero
    @State private var insetScale: CGFloat = 1
    @State private var insetBase: CGFloat = 1
    let finish: () -> Void
    let selectedLook: Look
    let selectedStrength: Double
    let selectedTone: Double
    let selectedChroma: Double
    @State private var sampleTone = 0.0
    @State private var sampleChroma = 0.0
    @State private var sampleStrength = 1.0
    @State private var sampleBody = CameraBody.modern
    @State private var sampleLook = 0
    @State private var sampleZoom = 1.0
    @State private var sampleNote = ""
    @State private var sampleLive = false
    @State private var sampleDual = false
    @State private var sampleExposure = 0.0
    private let titles = ["欢迎使用 Finnera","取景与变焦","摄影风格与调色盘","对焦与曝光","双摄构图","实况照片","影像手账","照片信息与隐私","特殊相机","照片与录像"]
    private let icons = ["camera.aperture","camera","camera.filters","slider.horizontal.3","rectangle.on.rectangle","livephoto","pencil.and.outline","info.circle","camera.aperture","photo.on.rectangle"]
    private let details = ["在设备上完成拍摄与创作。","切换照片与录像，点击取景对焦，捏合或选择焦段。","点击摄影风格展开分类，长按收藏；精细调色可调整强度、影调和色彩。","在专业面板调节设备支持的 ISO、快门、曝光、对焦与白平衡。","支持的设备可开启双摄，拖动、捏合小窗，双击交换主副画面。","支持的拍摄配置可开启实况照片；开启后部分风格和画幅不可用。","拍摄后打开照片预览，进入影像手账，添加手写、文字、装饰与拼贴，再独立保存。","点击照片信息按钮查看机型、摄影参数和位置。定位默认关闭，可在设置中授权。","点击顶部相机型号选择原生、CCD、胶片或人像相机。特殊机身具有独立布局。","底部选择照片或录像，中央快门拍摄，左下角查看照片，右下角切换镜头。"]
    private let chapters = [1, 2, 8, 3, 6]
    private let chapterTitles = ["全新 Finnera 相机", "拍出专属风格", "不止一种相机", "掌控每一刻", "把照片变成记忆"]
    private let chapterDetails = ["点击取景对焦，滑动焦段，让拍摄回归直觉。", "选择胶片或数码风格，在调色盘中找到自己的色彩。", "从原生相机到复古 CCD，选择不同的机身与成像风格。", "调整曝光，探索双摄构图与实况照片。", "拍摄、编辑、手写记录。定位与其他权限由你决定。"]
    private var lesson: Int { chapters[min(max(page, 0), chapters.count - 1)] }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { endPractice(); finish() } label: {
                    Image(systemName: "xmark").font(.system(size: 17)).frame(width: 44, height: 44)
                }.accessibilityLabel("关闭教程")
                Spacer()
                Button(page == chapters.count - 1 ? "开始拍摄" : "下一项") {
                    if page >= chapters.count - 1 { endPractice(); finish() }
                    else { withAnimation(.easeInOut(duration: 0.25)) { page += 1 } }
                }.frame(minHeight: 44)
            }.buttonStyle(.plain).padding(.horizontal, 16)
            TabView(selection: $page) {
                ForEach(chapters.indices, id: \.self) { index in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            Text(chapterTitles[index]).font(.system(.largeTitle, design: .default, weight: .bold))
                            Text(chapterDetails[index]).font(.body).foregroundStyle(.white.opacity(0.78))
                            VStack(spacing: 20) {
                                demo(chapters[index])
                                if index == 3 { demo(4); demo(5) }
                                if index == 4 { demo(7); demo(9) }
                            }.frame(maxWidth: 440).frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        }.frame(maxWidth: 560).padding(.horizontal, 28).padding(.top, 30).frame(maxWidth: .infinity, alignment: .top)
                    }.modifier(SoftCameraEdges()).tag(index)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 0) {
                ForEach(chapters.indices, id: \.self) { index in
                    Button { withAnimation(.easeInOut(duration: 0.25)) { page = index } } label: {
                        Circle().fill(page == index ? Color.white : Color.white.opacity(0.35))
                            .frame(width: 8, height: 8).frame(width: 24, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("第 \(index + 1) 页")
                        .accessibilityAddTraits(page == index ? .isSelected : [])
                }
            }.padding(.bottom, 12)
        }.background(Color(white: 0.125).ignoresSafeArea())
        .foregroundColor(.white).preferredColorScheme(.dark)
        .onAppear { page = min(max(page, 0), chapters.count - 1) }
        .onDisappear { endPractice() }
        .onChange(of: sampleTone) { _ in refreshPracticeGrade() }
        .onChange(of: sampleChroma) { _ in refreshPracticeGrade() }
        .onChange(of: sampleStrength) { _ in refreshPracticeGrade() }
        .onChange(of: page) { _ in Feedback.selection(); endPractice() }
        .onChange(of: sampleZoom) { value in if practiceCamera && lesson == 1 { camera.setZoom(CGFloat(value), animated: false) } }
        .onChange(of: sampleExposure) { value in if practiceCamera && lesson == 3 { camera.applyBias(Float(value)) } }
        .onChange(of: sampleLook) { _ in if practiceCamera && lesson == 2 { refreshPracticeGrade(); Feedback.selection() } }
    }
    private func refreshPracticeGrade() {
        guard practiceCamera, lesson == 2 else { return }
        camera.updateLiveLook([.natural,.film,.ccd,.portrait][sampleLook], strength: sampleStrength, tone: sampleTone, chroma: sampleChroma)
    }
    private func beginPractice() {
        originalZoom = camera.zoom; originalBias = camera.exposureBias
        sampleZoom = Double(camera.zoom); sampleExposure = Double(camera.exposureBias)
        practiceCamera = true; camera.start()
        refreshPracticeGrade()
    }
    private func endPractice() {
        if practiceCamera {
            camera.setZoom(originalZoom,animated:false); camera.applyBias(originalBias)
            camera.updateLiveLook(selectedLook,strength:selectedStrength,tone:selectedTone,chroma:selectedChroma)
            camera.stop(); practiceCamera = false
        }
        practiceDual = false
    }
    private var practicePreview: some View {
        CameraPreview(session:camera.session,onFocus:{ camera.focusAt($0) },device:camera.activeDevice,onRotation:{ camera.updateCaptureAngle($0) },onPreviewRotation:{ camera.updatePreviewAngle($0) })
            .overlay { if lesson == 2, let frame = camera.filteredFrame { Image(decorative:frame,scale:1).resizable().scaledToFill().allowsHitTesting(false) } }
            .frame(height:180).clipped().clipShape(RoundedRectangle(cornerRadius:18))
    }
    @ViewBuilder private func demo(_ index:Int) -> some View {
        switch index {
        case 1:
            VStack {
                if practiceCamera {
                    CameraPreview(session:camera.session,onFocus:{ camera.focusAt($0) },device:camera.activeDevice,onRotation:{ camera.updateCaptureAngle($0) },onPreviewRotation:{ camera.updatePreviewAngle($0) })
                        .frame(height:180).clipShape(RoundedRectangle(cornerRadius:18))
                    Text("点击取景画面练习对焦").font(.caption)
                } else { Button("开启真实取景练习") { beginPractice() }.modifier(CameraButton()) }
                Text(String(format:"%.1f×",sampleZoom)).font(.title.monospacedDigit()); Slider(value:$sampleZoom,in:Double(min(camera.minZoom,camera.maxZoom))...Double(max(camera.minZoom+0.01,camera.maxZoom))); Text("试试调整焦段").font(.caption) }.padding().modifier(PaletteSurface())
        case 2:
            VStack {
                if practiceCamera { practicePreview } else { Button("开启实时滤镜对比") { beginPractice() }.modifier(CameraButton()) }
                Picker("风格示意",selection:$sampleLook) { ForEach(0..<4) { i in Text(["原色","胶片","CCD","人像"][i]).tag(i) } }.pickerStyle(.segmented)
                FinneraColorFineTune(tone: $sampleTone, chroma: $sampleChroma, strength: $sampleStrength, compact: true)
                Text("使用真实取景与相机滤镜，不拍摄或保存照片").font(.caption)
            }.padding().modifier(PaletteSurface())
        case 3:
            VStack { if practiceCamera { practicePreview } else { Button("开启实时曝光练习") { beginPractice() }.modifier(CameraButton()) }; Text(String(format:"EV %+.1f",sampleExposure)).monospacedDigit(); Slider(value:$sampleExposure,in:Double(min(camera.minBias,-0.01))...Double(max(camera.maxBias,0.01))); Text("试试调整曝光补偿").font(.caption) }.padding().modifier(PaletteSurface())
        case 4:
            VStack { ZStack(alignment:sampleDual ? .bottomLeading : .topTrailing) { RoundedRectangle(cornerRadius:16).fill(Color.gray.opacity(0.3)); RoundedRectangle(cornerRadius:10).fill(Color.gray).frame(width:70*insetScale,height:90*insetScale).padding(8).offset(insetOffset).gesture(DragGesture().onChanged { v in insetOffset = CGSize(width:min(0,max(-160,v.translation.width)),height:min(55,max(0,v.translation.height))) }).simultaneousGesture(MagnificationGesture().onChanged { v in insetScale = min(1.4,max(0.6,insetBase*v)) }.onEnded { _ in insetBase = insetScale }) }.frame(height:160); Button("交换画面示意") { withAnimation { sampleDual.toggle() } }.modifier(CameraButton()) }
        case 5:
            Toggle("实况开关示意",isOn:$sampleLive).padding().modifier(PaletteSurface())
        case 6:
            VStack { TextField("试写一句笔记",text:$sampleNote).textFieldStyle(.roundedBorder); ZStack { RoundedRectangle(cornerRadius:12).fill(Color.gray.opacity(0.3)); Text(sampleNote.isEmpty ? "今天的记忆" : sampleNote).font(.custom("Noteworthy-Bold",size:22)); JournalCanvas(canvas:practiceCanvas) }.frame(height:150).onAppear { practiceCanvas.tool = PKInkingTool(.pen,color:.white,width:4) }; Button("清除练习笔迹") { practiceCanvas.drawing = PKDrawing() } }.padding().modifier(PaletteSurface())
        case 7:
            Label("定位需主动授权",systemImage:"location.slash").padding().modifier(PaletteSurface())
        case 8:
            VStack {
                ForEach(CameraBody.allCases, id: \.self) { item in
                    Button { sampleBody = item } label: {
                        HStack { Text(item.rawValue).monospaced(); Text(item.title); Spacer(); if sampleBody == item { Image(systemName: "checkmark.circle.fill") } }
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                Text("此处仅练习选择，不改变正式相机设置").font(.caption)
            }.padding().modifier(PaletteSurface())
        case 9:
            Label("照片与录像使用底部模式选择器", systemImage: "camera")
            Label("拍摄后可查看、编辑或保存", systemImage: "photo")
        default:
            EmptyView()
        }
    }
}


private struct FinneraColorFineTune: View {
    @Binding var tone: Double
    @Binding var chroma: Double
    @Binding var strength: Double
    let compact: Bool
    @State private var textureTab = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach([false, true], id: \.self) { texture in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { textureTab = texture }
                    } label: {
                        Text(texture ? "强度" : "调色盘")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background { if textureTab == texture { Capsule().fill(.white.opacity(0.16)) } }
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(.black.opacity(0.4), in: Capsule())
            HStack(spacing: 16) {
                if textureTab {
                    VStack(spacing: 12) {
                        Text("风格强度").font(.caption)
                        Text("\(Int(strength * 100))").font(.title2.monospacedDigit())
                        Slider(value: $strength, in: 0...1).tint(.white).accessibilityLabel("风格强度")
                    }.frame(height: 110)
                } else {
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(
                                LinearGradient(colors: [Color(red: 0.88, green: 0.79, blue: 0.67), Color(white: 0.48), Color(red: 0.16, green: 0.19, blue: 0.25)], startPoint: .topTrailing, endPoint: .bottomLeading))
                            // Distance-responsive grid adapted from XYSlider by Andrew Janson (MIT).
                            Canvas { context, size in
                                let point = CGPoint(x: 8 + (size.width - 16) * CGFloat((chroma + 1) / 2), y: 8 + (size.height - 16) * CGFloat((1 - tone) / 2))
                                for row in 0...10 {
                                    for col in 0...10 {
                                        let pos = CGPoint(x: 8 + (size.width - 16) * CGFloat(col) / 10, y: 8 + (size.height - 16) * CGFloat(row) / 10)
                                        let distance = hypot(pos.x - point.x, pos.y - point.y)
                                        let scale = max(1, 2 - distance / 50)
                                        let opacity = row == 5 || col == 5 ? 0.75 : Double(max(0.2, 1 - distance / 100)) * 0.65
                                        let radius = 0.65 * scale
                                        context.fill(Path(ellipseIn: CGRect(x: pos.x - radius, y: pos.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(opacity)))
                                    }
                                }
                            }
                            Circle().fill(.white).frame(width: 11, height: 11)
                                .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
                                .position(x: 8 + (w - 16) * CGFloat((chroma + 1) / 2), y: 8 + (h - 16) * CGFloat((1 - tone) / 2))
                        }.clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            chroma = min(1, max(-1, Double((v.location.x - 8) / max(1, w - 16)) * 2 - 1))
                            tone = min(1, max(-1, 1 - Double((v.location.y - 8) / max(1, h - 16)) * 2))
                        })
                        .accessibilityLabel("影调与色彩调色盘")
                    }.frame(width: 110, height: 110)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("影调").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%+d", Int(tone * 100))).font(.headline.monospacedDigit())
                        Text("色彩").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%+d", Int(chroma * 100))).font(.headline.monospacedDigit())
                    }
                    Spacer(minLength: 0)
                }
                Button { tone = 0; chroma = 0; strength = 1 } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("重置调色")
            }
        }.padding(12).frame(maxWidth: 340)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22))
        .foregroundColor(.white)
    }
}

private struct FinneraProPanel: View {
    @ObservedObject var camera: Camera
    let compact: Bool
    let close: () -> Void
    var body: some View {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Text("专业参数").font(.headline); Spacer(); Button { close() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) } }
                            
                    if !camera.liveEnabled && camera.dataVideo {
                        Section(header: Text("人像 · Vision 软件处理")) {
                            Text("自然美肤")
                            Slider(value: $camera.portrait.skin, in: 0...1).accessibilityLabel("自然美肤")
                            Text("背景虚化")
                            Slider(value: $camera.portrait.blur, in: 0...1).accessibilityLabel("背景虚化")
                            Button("关闭人像处理") { camera.portrait = PortraitSettings() }
                        }
                    }
                    if camera.dataVideo {
                        Toggle("高光警示", isOn: $camera.monitoring.clipping)
                        Toggle("峰值对焦", isOn: $camera.monitoring.peaking)
                    }
                    Button("恢复自动参数") { camera.resetPro() }
                    Section(header: Text("曝光")) {
                        if camera.maxBias > camera.minBias && !camera.manualExposure {
                            Text(String(format: "EV %+.1f", camera.exposureBias))
                            Slider(value: Binding(get: { camera.exposureBias }, set: { camera.applyBias($0) }), in: camera.minBias...camera.maxBias)
                        }
                        if camera.manualSupported {
                            Toggle("手动曝光", isOn: $camera.manualExposure).onChange(of: camera.manualExposure) { _ in camera.applyExposure() }
                            if camera.manualExposure {
                                Text("ISO \(Int(camera.iso))")
                                if camera.maxISO > camera.minISO {
                                    Slider(value: $camera.iso, in: camera.minISO...camera.maxISO).onChange(of: camera.iso) { _ in camera.applyExposure() }
                                }
                                Text(String(format: "快门 %.4f 秒", camera.shutter))
                                if camera.maxShutter > camera.minShutter && camera.minShutter > 0 {
                                    Slider(value: Binding(get: { log(max(camera.shutter, camera.minShutter)) }, set: { camera.shutter = exp($0); camera.applyExposure() }), in: log(camera.minShutter)...log(camera.maxShutter))
                                }
                            }
                        }
                    }
                    if camera.whiteBalanceSupported {
                        Section(header: Text("白平衡")) {
                            Toggle("手动白平衡", isOn: $camera.manualWhiteBalance).onChange(of: camera.manualWhiteBalance) { _ in camera.applyWhiteBalance() }
                            if camera.manualWhiteBalance {
                                Text("色温 \(Int(camera.temperature)) K")
                                Slider(value: $camera.temperature, in: 2500...10000).onChange(of: camera.temperature) { _ in camera.applyWhiteBalance() }
                                Text("色调 \(Int(camera.tint))")
                                Slider(value: $camera.tint, in: -100...100).onChange(of: camera.tint) { _ in camera.applyWhiteBalance() }
                            }
                        }
                    }
                    if camera.focusSupported {
                        Section(header: Text("对焦")) {
                            Slider(value: Binding(get: { camera.focus }, set: { camera.applyFocus($0) }), in: 0...1)
                            Button("恢复自动对焦") { camera.autoFocus() }
                        }
                    }
                
                        }.padding(12)
                    }.frame(maxWidth: 320, maxHeight: compact ? 120 : 220).modifier(SoftCameraEdges()).modifier(PaletteSurface())
                    
    }
}

private struct FinneraFramingOverlay: View {
    let ratio: CGFloat
    let style: CameraBody
    private var panoramic: Bool { abs(ratio - 24.0 / 65) < 0.000001 }
    private var caption: String { panoramic ? "XPan  65:24" : style.rawValue + "  /  " + NSLocalizedString(style.title, comment: "") }
    private var footer: String {
        switch style {
        case .analog: return "135  •  FILM"
        case .digital, .midnight: return "CCD"
        case .portrait: return "SOFT  •  PORTRAIT"
        case .modern: return ""
        }
    }
    var body: some View {
        GeometryReader { geo in
            let size = Framing.fit(geo.size, ratio: ratio)
            let width = size.width, height = size.height
            ZStack {
                Rectangle().fill(Color.black.opacity(0.72))
                    .overlay(Rectangle().frame(width: width, height: height).blendMode(.destinationOut))
                    .compositingGroup()
                Rectangle().strokeBorder(style.accent.opacity(0.65), lineWidth: 1)
                    .frame(width: width, height: height)
                VStack {
                    Text(caption).font(Font.caption.monospaced()).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    if !panoramic && !footer.isEmpty { Text(footer).font(Font.caption2.monospaced()) }
                }.padding(12).frame(width: width, height: height)
            }.frame(width: geo.size.width, height: geo.size.height).foregroundColor(style.accent)
        }.allowsHitTesting(false).transition(.opacity)
    }
}

private struct FinneraRecordingBadge: View {
    let start: Date
    let elapsed: Int?
    var body: some View {
        VStack {
            TimelineView(.periodic(from: start, by: 1)) { context in
                let seconds = elapsed ?? max(0, Int(context.date.timeIntervalSince(start)))
                let label = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                Text(label).font(Font.body.monospaced().weight(.semibold))
                    .padding(8).background(Color.red, in: Capsule())
            }
            Spacer()
        }.padding(.top, 64).allowsHitTesting(false)
    }
}

/* Third-party notice: https://github.com/lushm0nstera/XYSlider
MIT License

Copyright (c) 2025 Andrew Janson

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/
