import SwiftUI
import CoreImage
import ImageIO

struct Recipe: Codable, Equatable {
    var look: Look = .natural
    var strength = 1.0
    var tone = 0.0
    var chroma = 0.0
    var ratio: CGFloat?
    var portrait = PortraitSettings()
    var turns = 0
    var ev = 0.0, contrast = 1.0, highlights = 1.0, shadows = 0.0
    var temperature = 6500.0, tint = 0.0, sharpness = 0.0
    var grain = 0.0, vignette = 0.0, bloom = 0.0

    func process(_ source: CIImage) -> CIImage {
        let raw = source.oriented([CGImagePropertyOrientation.up, .right, .down, .left][turns % 4])
        let frame = ratio.map { raw.cropped(to: Framing.crop(raw.extent, ratio: $0)) } ?? raw
        var image = PortraitRenderer().render(frame, settings: portrait, live: false)
        if ev != 0 { image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
        if highlights != 1 || shadows != 0 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": highlights, "inputShadowAmount": shadows])
        }
        if temperature != 6500 || tint != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: temperature, y: tint)])
        }
        if contrast != 1 { image = image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: contrast]) }
        image = look.process(image, strength: strength, tone: tone, chroma: chroma)
        if sharpness > 0 { image = image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: sharpness]) }
        if grain > 0 { image = Emulsion.texture(image, digital: false, amount: grain) }
        if vignette > 0 { image = image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: vignette]) }
        if bloom > 0 {
            image = image.clampedToExtent().applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: max(frame.extent.width, frame.extent.height) / 180, kCIInputIntensityKey: bloom])
        }
        return image.cropped(to: frame.extent)
    }

    func render(_ data: Data) -> Data? {
        if self == Recipe() { return data }
        guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return Look.context.jpegRepresentation(of: process(raw), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.97])
    }
}

struct DevelopView: View {
    let original: Data
    @State var recipe: Recipe
    let apply: (Recipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var undo: [Recipe] = []
    @State private var redo: [Recipe] = []
    @State private var preview: CGImage?
    @State private var comparing = false
    @State private var failed = false
    @State private var before: Recipe?
    @State private var source: CIImage?
    private func remember(_ old: Recipe) {
        if old != recipe { undo.append(old); redo.removeAll() }
    }
    private func adjustment(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(LocalizedStringKey(name)).frame(minWidth: 64, alignment: .leading)
            Slider(value: value, in: range, onEditingChanged: { active in
                if active { before = recipe } else if let old = before { remember(old); before = nil }
            }).accessibilityLabel(name)
            Text(value.wrappedValue.formatted(.number.precision(.fractionLength(2))))
                .monospacedDigit().frame(minWidth: 56)
        }.font(.caption)
    }
    private var controls: some View {
        VStack {
            HStack {
                Menu(LocalizedStringKey(recipe.look.rawValue)) {
                    ForEach(Look.allCases, id: \.self) { look in
                        Button(LocalizedStringKey(look.rawValue)) { let old = recipe; recipe.look = look; remember(old) }
                    }
                }
                Spacer()
                Menu("裁切") {
                    Button("原始") { let old = recipe; recipe.ratio = nil; remember(old) }
                    Button("方形") { let old = recipe; recipe.ratio = 1; remember(old) }
                    Button("4:3") { let old = recipe; recipe.ratio = 0.75; remember(old) }
                    Button("16:9") { let old = recipe; recipe.ratio = 0.5625; remember(old) }
                    Button("XPan 65:24") { let old = recipe; recipe.ratio = 24.0 / 65; remember(old) }
                }
                Button("旋转") { let old = recipe; recipe.turns = (recipe.turns + 1) % 4; remember(old) }
            }.frame(minHeight: 44)
            Group {
                adjustment("强度", $recipe.strength, 0...1)
                adjustment("曝光", $recipe.ev, -3...3)
                adjustment("对比度", $recipe.contrast, 0.6...1.5)
                adjustment("高光", $recipe.highlights, 0...1)
                adjustment("阴影", $recipe.shadows, 0...1)
                adjustment("色温", $recipe.temperature, 2500...10000)
                adjustment("色调", $recipe.tint, -100...100)
                adjustment("饱和度", $recipe.chroma, -1...1)
            }
            Group {
                adjustment("锐化", $recipe.sharpness, 0...1)
                adjustment("颗粒", $recipe.grain, 0...1)
                adjustment("暗角", $recipe.vignette, 0...2)
                adjustment("柔光", $recipe.bloom, 0...0.6)
                adjustment("自然美肤", $recipe.portrait.skin, 0...1)
                adjustment("软件虚化", $recipe.portrait.blur, 0...1)
            }
        }.padding()
    }
    var body: some View {
        VStack {
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("撤销") { if let last = undo.popLast() { redo.append(recipe); recipe = last } }.disabled(undo.isEmpty)
                Button("重做") { if let next = redo.popLast() { undo.append(recipe); recipe = next } }.disabled(redo.isEmpty)
                Spacer()
                Button("完成") { apply(recipe); dismiss() }.disabled(failed || preview == nil)
            }.padding()
            if failed { Text("无法处理原片") }
            else if comparing, let image = UIImage(data: original) { Image(uiImage: image).resizable().scaledToFit() }
            else if let preview { Image(decorative: preview, scale: 1).resizable().scaledToFit() }
            else { ProgressView() }
            Spacer()
            Button(comparing ? "查看调整" : "查看原片") { comparing.toggle() }
            ScrollView { controls }.modifier(SoftCameraEdges()).frame(maxHeight: 235)
        }.task(id: recipe) {
            let snapshot = recipe, data = original
            do { try await Task.sleep(nanoseconds: 85000000) } catch { return }
            if source == nil {
                source = await Task.detached(priority: .userInitiated) {
                    guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil as CIImage? }
                    let factor = min(1, 1260 / max(raw.extent.width, raw.extent.height))
                    return raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
                }.value
            }
            guard let source, !Task.isCancelled else { failed = source == nil; return }
            let frame = await Task.detached(priority: .userInitiated) {
                let image = snapshot.process(source)
                return Look.context.createCGImage(image, from: image.extent)
            }.value
            if !Task.isCancelled { preview = frame; failed = frame == nil }
        }
    }
}
