import SwiftUI
import CoreImage

struct LookSample: Identifiable {
    let id = UUID()
    let image: CGImage
}

/// Serial, bounded work. No fifty-way burst of CI renders when a panel opens.
private actor SampleRenderer {
    static let shared = SampleRenderer()
    private var cache = NSCache<NSString, CGImage>()
    init() { cache.countLimit = 56; cache.totalCostLimit = 12 * 1024 * 1024 }
    func render(_ look: Look, on sample: LookSample) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = (sample.id.uuidString + look.rawValue) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let input = CIImage(cgImage: sample.image)
        let scale = min(1, 200 / max(input.extent.width, input.extent.height))
        let fitted = input.transformed(by: .init(scaleX: scale, y: scale))
        let result = look.process(fitted, strength: 1, tone: 0, chroma: 0, preview: true)
        guard let image = Look.context.createCGImage(result, from: result.extent) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

private struct SampleTile: View {
    let sample: LookSample?
    let look: Look
    let selected: Bool
    let favorite: Bool
    @State private var thumbnail: CGImage?
    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                        .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: StudioMetrics.innerRadius))
                } else {
                    Color(uiColor: .tertiarySystemFill).frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: StudioMetrics.innerRadius))
                }
                if favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(StudioColor.active).padding(4) }
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: StudioMetrics.innerRadius + 2)
                        .strokeBorder(StudioColor.active, lineWidth: 2).padding(-3)
                }
            }
            Text(LocalizedStringKey(look.rawValue)).font(.caption2.weight(selected ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.78)
                .foregroundStyle(selected ? StudioColor.active : Color.primary)
        }
        .frame(width: 72, height: 84).contentShape(Rectangle())
        .task(id: sample?.id) {
            thumbnail = nil
            guard let sample else { return }
            let result = await SampleRenderer.shared.render(look, on: sample)
            if !Task.isCancelled { thumbnail = result }
        }
    }
}

struct LookBrowser: View {
    @Binding var selection: Look
    let sample: LookSample?
    var tune: (() -> Void)?
    var close: (() -> Void)?
    @State private var section = "全部"
    @AppStorage("finnera.look.favorites") private var stored = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var favorites: Set<String> { Set(stored.split(separator: "|").map(String.init)) }
    private var options: [Look] {
        Look.allCases.filter { item in
            switch section {
            case "全部": return true
            case "收藏": return favorites.contains(item.rawValue)
            default: return section == item.category
            }
        }
    }
    private func toggle(_ item: Look) {
        var result = favorites
        if !result.insert(item.rawValue).inserted { result.remove(item.rawValue) }
        stored = result.sorted().joined(separator: "|")
    }
    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(["全部", "收藏", "胶片", "数码", "人像", "电影", "风景"], id: \.self) { title in
                    Button { section = title } label: {
                        Text(LocalizedStringKey(title)).font(.caption.weight(.medium))
                            .foregroundStyle(section == title ? StudioColor.active : Color.secondary)
                            .padding(.horizontal, 6).frame(minWidth: StudioMetrics.touch, minHeight: StudioMetrics.touch)
                            .contentShape(Rectangle())
                    }.accessibilityAddTraits(section == title ? .isSelected : [])
                }
            }
        }.modifier(SoftCameraEdges())
    }
    var body: some View {
        VStack(spacing: 0) {
            if let tune, let close {
                HStack(spacing: 0) {
                    Button { toggle(selection) } label: {
                        StudioSymbol(favorites.contains(selection.rawValue) ? "star.fill" : "star")
                    }.accessibilityLabel(favorites.contains(selection.rawValue) ? "取消收藏" : "收藏风格")
                    Text(LocalizedStringKey(selection.rawValue)).font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    Button(action: tune) { StudioSymbol("slider.horizontal.3") }.accessibilityLabel("精细调色")
                    Button(action: close) { StudioSymbol("xmark") }.accessibilityLabel("收起摄影风格")
                }
            }
            categories
            if options.isEmpty {
                Text("长按风格即可收藏").font(.caption).foregroundStyle(.secondary).frame(height: 84)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 0) {
                            ForEach(options, id: \.self) { look in
                                Button {
                                    if look != selection { selection = look; Feedback.selection() }
                                } label: {
                                    SampleTile(sample: sample, look: look, selected: selection == look,
                                               favorite: favorites.contains(look.rawValue))
                                }.id(look).accessibilityAddTraits(look == selection ? .isSelected : [])
                                    .contextMenu {
                                        Button { toggle(look) } label: {
                                            Label(favorites.contains(look.rawValue) ? "取消收藏" : "收藏风格", systemImage: "star")
                                        }
                                    }
                            }
                        }
                    }.modifier(SoftCameraEdges()).frame(height: 88)
                        .onAppear { proxy.scrollTo(selection, anchor: .center) }
                        .onChange(of: section) { _, _ in
                            if let first = options.first { proxy.scrollTo(options.contains(selection) ? selection : first, anchor: .center) }
                        }
                        .onChange(of: selection) { _, look in
                            withAnimation(StudioMotion.panel(reduced)) { proxy.scrollTo(look, anchor: .center) }
                        }
                }
            }
        }.buttonStyle(.plain)
    }
}

struct PalettePad: View {
    @Binding var tone: Double
    @Binding var chroma: Double
    @Binding var strength: Double
    var back: () -> Void
    var close: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: back) { StudioSymbol("chevron.left") }.accessibilityLabel("返回风格")
                Text("精细调色").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Button { tone = 0; chroma = 0; strength = 1 } label: { StudioSymbol("arrow.counterclockwise") }
                    .accessibilityLabel("重置调色")
                Button(action: close) { StudioSymbol("xmark") }.accessibilityLabel("关闭")
            }
            HStack(spacing: 14) {
                pad.frame(width: 106, height: 106)
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "T %+.0f   C %+.0f", tone * 100, chroma * 100))
                        .studioReadout().lineLimit(1).minimumScaleFactor(0.7)
                    Text("强度 \(Int(strength * 100))%").font(.caption.monospacedDigit())
                    Slider(value: $strength, in: 0...1).tint(StudioColor.active)
                        .frame(minHeight: StudioMetrics.touch).accessibilityLabel("风格强度")
                }
            }.padding(.horizontal, 4)
        }.buttonStyle(.plain)
    }
    private var pad: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Color(white: 0.17)
                // Distance-responsive grid adapted from XYSlider by Andrew Janson (MIT).
                Canvas { context, size in
                    let point = CGPoint(x: 8 + (size.width - 16) * CGFloat((chroma + 1) / 2),
                                        y: 8 + (size.height - 16) * CGFloat((1 - tone) / 2))
                    for row in 0...10 {
                        for column in 0...10 {
                            let pos = CGPoint(x: 8 + (size.width - 16) * CGFloat(column) / 10,
                                              y: 8 + (size.height - 16) * CGFloat(row) / 10)
                            let distance = hypot(pos.x - point.x, pos.y - point.y)
                            let radius = 0.65 * max(1, 2 - distance / 50)
                            let alpha = row == 5 || column == 5 ? 0.8 : Double(max(0.18, 1 - distance / 100)) * 0.65
                            context.fill(Path(ellipseIn: CGRect(x: pos.x - radius, y: pos.y - radius,
                                                                width: radius * 2, height: radius * 2)),
                                         with: .color(.white.opacity(alpha)))
                        }
                    }
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)),
                                 with: .color(StudioColor.active))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: StudioMetrics.innerRadius))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                chroma = min(1, max(-1, Double((v.location.x - 8) / max(1, w - 16)) * 2 - 1))
                tone = min(1, max(-1, 1 - Double((v.location.y - 8) / max(1, h - 16)) * 2))
            })
            .accessibilityRepresentation {
                VStack {
                    Slider(value: $tone, in: -1...1) { Text("影调") }
                    Slider(value: $chroma, in: -1...1) { Text("色彩") }
                }
            }
        }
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
