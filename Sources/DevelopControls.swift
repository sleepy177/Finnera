import Foundation

/// Parameter definitions are shared by the ruler, nudge buttons, VoiceOver and single-item reset.
enum DevelopTool: String, CaseIterable {
    case light = "光效", color = "颜色", looks = "风格", crop = "构图", detail = "细节"
    case mix = "HSL", curve = "曲线", grading = "分级", local = "局部", portrait = "人像"

    var symbol: String {
        switch self {
        case .light: return "sun.max"
        case .color: return "drop"
        case .looks: return "camera.filters"
        case .crop: return "crop.rotate"
        case .detail: return "circle.lefthalf.filled"
        case .mix: return "slider.horizontal.3"
        case .curve: return "chart.xyaxis.line"
        case .grading: return "circle.hexagongrid"
        case .local: return "scope"
        case .portrait: return "person.crop.circle"
        }
    }

    func fields(band: Int, channel: Int) -> [DevelopParameter] {
        switch self {
        case .looks:
            return [.init("强度", \.strength, 0...1)]
        case .light:
            return [.init("曝光", \.ev, -3...3, step: 0.05, unit: .ev),
                    .init("鲜明度", \.fine.brilliance),
                    .init("高光", \.highlights, 0...1), .init("阴影", \.shadows, -1...1),
                    .init("对比度", \.contrast, 0.6...1.5),
                    .init("亮度", \.fine.brightness), .init("黑点", \.fine.black)]
        case .color:
            return [.init("饱和度", \.fine.saturation), .init("自然饱和度", \.fine.vibrance),
                    .init("色温", \.temperature, 2500...10000, step: 50, unit: .kelvin),
                    .init("色调", \.tint, -100...100, step: 1, unit: .number),
                    .init("风格影调", \.tone), .init("风格色彩", \.chroma)]
        case .detail:
            return [.init("锐度", \.sharpness, 0...1), .init("清晰度", \.fine.clarity, 0...1),
                    .init("降噪", \.fine.reduction, 0...1), .init("颗粒", \.grain, 0...1),
                    .init("暗角", \.vignette, 0...2), .init("柔光", \.bloom, 0...0.6)]
        case .portrait:
            return [.init("自然美肤", \.portrait.skin, 0...1), .init("软件虚化", \.portrait.blur, 0...1)]
        case .mix:
            return [.init("色相", \.fine.grade[band: band].hue, -30...30, step: 1, unit: .degrees),
                    .init("饱和度", \.fine.grade[band: band].saturation),
                    .init("明度", \.fine.grade[band: band].lightness)]
        case .curve:
            return [.init("暗部", \.fine.grade[curve: channel].shadows, -0.12...0.12, step: 0.002, unit: .curve),
                    .init("中间调", \.fine.grade[curve: channel].middle, -0.12...0.12, step: 0.002, unit: .curve),
                    .init("亮部", \.fine.grade[curve: channel].lights, -0.12...0.12, step: 0.002, unit: .curve)]
        case .grading:
            return [.init("阴影浓度", \.fine.grade.shadowAmount, 0...1),
                    .init("阴影色相", \.fine.grade.shadowHue, 0...360, step: 1, unit: .degrees),
                    .init("高光浓度", \.fine.grade.highlightAmount, 0...1),
                    .init("高光色相", \.fine.grade.highlightHue, 0...360, step: 1, unit: .degrees),
                    .init("平衡", \.fine.grade.balance)]
        case .local:
            return [.init("局部曝光", \.fine.radialEV, -2...2, step: 0.05, unit: .ev),
                    .init("范围", \.fine.radius, 0.03...1.5),
                    .init("水平", \.fine.radialX, 0...1),
                    .init("垂直", \.fine.radialY, 0...1)]
        case .crop:
            return [.init("放大", \.fine.magnification, 1...8, step: 0.05, unit: .multiplier),
                    .init("水平", \.fine.cropX), .init("垂直", \.fine.cropY)]
        }
    }
}

struct DevelopParameter: Identifiable {
    enum Unit { case percentage, ev, multiplier, degrees, number, kelvin, curve }
    let id: String
    let path: WritableKeyPath<Recipe, Double>
    let range: ClosedRange<Double>
    let step: Double
    let unit: Unit
    init(_ label: String, _ path: WritableKeyPath<Recipe, Double>, _ range: ClosedRange<Double> = -1...1,
         step: Double = 0.01, unit: Unit = .percentage) {
        id = label; self.path = path; self.range = range; self.step = step; self.unit = unit
    }
    var neutral: Double { Recipe()[keyPath: path] }
    func display(_ x: Double) -> String {
        switch unit {
        case .percentage: return String(format: "%.0f%%", x * 100)
        case .ev: return String(format: "%+.2f EV", x)
        case .multiplier: return String(format: "%.2f×", x)
        case .degrees: return String(format: "%.0f°", x)
        case .number: return String(format: "%+.0f", x)
        case .kelvin: return String(format: "%.0f K", x)
        case .curve: return String(format: "%+.1f%%", x * 100)
        }
    }
}
