import SwiftUI
import CoreImage
import ImageIO

/// Each editor owns one serial renderer. A queued, superseded job never starts a new decode or render.
private actor DevelopRenderer {
    private var source: LookSample?
    private let portrait = PortraitRenderer()
    func prepare(_ data: Data) -> LookSample? {
        if let source { return source }
        guard !Task.isCancelled, let image = PrintFrame.thumbnail(data, limit: 1600) else { return nil }
        let sample = LookSample(image: image)
        source = sample
        return sample
    }
    func image(_ recipe: Recipe, from sample: LookSample) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let input = CIImage(cgImage: sample.image)
        let frame = recipe.process(input, portraitRenderer: portrait)
        guard !Task.isCancelled else { return nil }
        return Look.context.createCGImage(frame, from: frame.extent, format: .RGBA8, colorSpace: Look.sRGB)
    }
}

enum DevelopFailure: LocalizedError {
    case unavailable, rendering
    var errorDescription: String? {
        switch self {
        case .unavailable: return "当前影像不可编辑，请重新打开"
        case .rendering: return "处理失败，已保留原片"
        }
    }
}

struct DevelopView: View {
    let original: Data
    @State var recipe: Recipe
    let apply: @MainActor (Recipe) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var renderer = DevelopRenderer()
    @State private var history = EditHistory<Recipe>()
    @State private var source: LookSample?
    @State private var preview: CGImage?
    @State private var rendered: Recipe?
    @State private var starting: Recipe?
    @State private var comparing = false
    @GestureState private var holding = false
    @State private var failure: String?
    @State private var saving = false
    @State private var failed = false
    @State private var tool = DevelopTool.light
    @State private var selection = 0
    @State private var band = 1
    @State private var channel = 0
    @State private var confirmExit = false
    @State private var framing: FineAdjustments?
    @State private var curveDrag: Int?
    @ScaledMetric(relativeTo: .body) private var trayHeight: CGFloat = 244

    private var trayScale: CGFloat {
        switch tool {
        case .light, .color, .detail: return 0.67
        case .portrait, .local: return 0.78
        case .grading, .mix, .crop: return 0.88
        case .curve, .looks: return 1.0
        }
    }
    private var fields: [DevelopParameter] { tool.fields(band: band, channel: channel) }
    private var field: DevelopParameter { fields[min(selection, fields.count - 1)] }
    private var showSource: Bool { comparing || holding }
    private var dirty: Bool { starting != nil && recipe != starting }
    private var neutral: Recipe {
        var value = Recipe()
        value.encoding = recipe.encoding
        value.seed = recipe.seed
        return value
    }
    private func begin() { history.begin(recipe) }
    private func end() { history.finish(recipe) }
    private func change(_ body: (inout Recipe) -> Void) {
        begin()
        var next = recipe
        body(&next)
        recipe = next
        comparing = false
        end()
    }
    private func resetField() {
        let item = field
        change { $0[keyPath: item.path] = item.neutral }
    }
    private func update(_ value: Double, for field: DevelopParameter) {
        if tool == .crop, selection > 0, recipe.fine.magnification <= 1, recipe.ratio == nil {
            recipe.fine.magnification = 1.2
        }
        if tool == .color && selection >= 4 && recipe.strength == 0 { recipe.strength = 1 }
        recipe[keyPath: field.path] = value
        comparing = false
    }
    private func commit() {
        guard !saving, rendered == recipe, !failed else { return }
        if !dirty { dismiss(); return }
        saving = true
        let settings = recipe
        Task { @MainActor in
            defer { saving = false }
            do { try await apply(settings); dismiss() }
            catch { failure = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.25 {
                    HStack(spacing: 8) {
                        stage
                        tray.frame(width: min(370, max(250, geo.size.width * 0.41)))
                    }
                } else {
                    VStack(spacing: 0) {
                        stage
                        tray.frame(height: min(geo.size.height * 0.54, max(158, trayHeight * trayScale)))
                    }
                }
            }
        }
        .background(StudioColor.backdrop.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(StudioColor.active)
        .disabled(saving)
        .interactiveDismissDisabled(saving || dirty)
        .onAppear { if starting == nil { starting = recipe } }
        .task(id: recipe) { await render(recipe) }
        .confirmationDialog("放弃这次编辑？", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("放弃编辑", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .alert("未能保存编辑", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    @MainActor private func render(_ settings: Recipe) async {
        guard let sample = await renderer.prepare(original) else {
            if !Task.isCancelled { failed = true }
            return
        }
        guard !Task.isCancelled else { return }
        if source == nil { source = sample }
        let image = await renderer.image(settings, from: sample)
        guard !Task.isCancelled, recipe == settings else { return }
        failed = image == nil
        if let image { preview = image; rendered = settings }
    }
    private var toolbar: some View {
        HStack(spacing: 0) {
            Button { if dirty { confirmExit = true } else { dismiss() } } label: { StudioSymbol("xmark") }
                .accessibilityLabel("取消")
            Spacer(minLength: 2)
            Button { recipe = history.previous(recipe); comparing = false } label: { StudioSymbol("arrow.uturn.backward") }
                .disabled(history.undo.isEmpty).accessibilityLabel("撤销")
            Button { recipe = history.next(recipe); comparing = false } label: { StudioSymbol("arrow.uturn.forward") }
                .disabled(history.redo.isEmpty).accessibilityLabel("重做")
            Button { comparing.toggle() } label: {
                StudioSymbol(showSource ? "eye.fill" : "eye").foregroundStyle(showSource ? StudioColor.active : .primary)
            }.accessibilityLabel(showSource ? "查看调整" : "查看原片").disabled(source == nil)
            Menu {
                Button("重置此项", action: resetField).disabled(recipe[keyPath: field.path] == field.neutral)
                Button("恢复原片") { let target = neutral; change { $0 = target } }.disabled(recipe == neutral)
                if recipe.encoding?.includesRAW != true {
                    Section("导出格式") {
                        ForEach([StillEncoding.jpeg, .heif], id: \.self) { encoding in
                            Button { change { $0.encoding = encoding } } label: {
                                if (recipe.encoding ?? .jpeg) == encoding { Label(encoding.rawValue, systemImage: "checkmark") }
                                else { Text(encoding.rawValue) }
                            }
                        }
                    }
                }
            } label: { StudioSymbol("ellipsis.circle") }.accessibilityLabel("重置与格式")
            Spacer(minLength: 2)
            Button(action: commit) {
                if saving { ProgressView().frame(width: 44, height: 44) }
                else { StudioSymbol("checkmark").foregroundStyle(StudioColor.active) }
            }.disabled(failed || preview == nil || rendered != recipe).accessibilityLabel("完成")
        }.buttonStyle(.plain).padding(.horizontal, StudioMetrics.margin)
    }

    private var stage: some View {
        GeometryReader { geo in
            ZStack {
                if failed {
                    ContentUnavailableView("无法处理原片", systemImage: "photo.badge.exclamationmark")
                } else if let image = showSource ? source?.image : preview {
                    let fit = min(geo.size.width / CGFloat(image.width), geo.size.height / CGFloat(image.height))
                    let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: size.width, height: size.height)
                        .overlay { if !comparing { interaction(size) } }
                        .accessibilityLabel(showSource ? "原片" : "调整后")
                    if showSource {
                        Text("原片").font(.caption.weight(.semibold)).padding(8)
                            .modifier(FloatingSurface()).allowsHitTesting(false)
                            .frame(maxHeight: .infinity, alignment: .top).padding(6)
                    }
                } else { ProgressView() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.clipped()
    }

    @ViewBuilder private func interaction(_ size: CGSize) -> some View {
        if tool == .local {
            let detail = recipe.fine
            let diameter = min(size.width, size.height) * detail.radius * 2
            ZStack {
                Color.clear
                Circle().strokeBorder(StudioColor.active, style: .init(lineWidth: 1, dash: [4, 4]))
                    .frame(width: diameter, height: diameter)
                    .overlay { Image(systemName: "plus").font(.caption).foregroundStyle(StudioColor.active) }
                    .position(x: size.width * detail.radialX, y: size.height * detail.radialY)
            }.clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                begin()
                recipe.fine.radialX = min(1, max(0, value.location.x / max(1, size.width)))
                recipe.fine.radialY = min(1, max(0, value.location.y / max(1, size.height)))
            }.onEnded { _ in end() })
            .accessibilityHidden(true)
        } else if tool == .crop {
            Canvas { context, bounds in
                var grid = Path()
                for n in [1.0, 2.0] {
                    let x = bounds.width * n / 3, y = bounds.height * n / 3
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: bounds.height))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: bounds.width, y: y))
                }
                context.stroke(grid, with: .color(.white.opacity(0.72)), lineWidth: 0.6)
            }.contentShape(Rectangle())
            .gesture(MagnifyGesture().simultaneously(with: DragGesture(minimumDistance: 3))
                .onChanged { event in
                    begin()
                    let base = framing ?? recipe.fine
                    if framing == nil { framing = base }
                    var next = base
                    next.magnification = min(8, max(1, base.magnification * (event.first?.magnification ?? 1)))
                    if let drag = event.second, let source {
                        let w = CGFloat(source.image.width), h = CGFloat(source.image.height)
                        let full = recipe.turns % 2 == 0 ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
                        let crop = recipe.cropRect(CGRect(origin: .zero, size: full))
                        let dx = (full.width - crop.width) * size.width / max(1, crop.width)
                        let dy = (full.height - crop.height) * size.height / max(1, crop.height)
                        if dx > 1 { next.cropX = min(1, max(-1, base.cropX - 2 * drag.translation.width / dx)) }
                        if dy > 1 { next.cropY = min(1, max(-1, base.cropY - 2 * drag.translation.height / dy)) }
                    }
                    recipe.fine = next
                }.onEnded { _ in framing = nil; end() })
            .accessibilityHidden(true)
        } else {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($holding) { _, state, _ in state = true })
        }
    }

    private var tray: some View {
        VStack(spacing: 4) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    toolOptions
                    if tool != .looks { parameterTabs }
                    ruler(field)
                }
            }.modifier(SoftCameraEdges()).scrollBounceBehavior(.basedOnSize)
            toolTabs
        }.padding(.horizontal, StudioMetrics.margin)
            .padding(.bottom, 4)
            .background(Color(uiColor: .systemBackground))
            .buttonStyle(.plain)
    }

    private var toolTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(DevelopTool.allCases, id: \.self) { item in
                        Button {
                            end(); framing = nil; curveDrag = nil
                            comparing = false
                            withAnimation(StudioMotion.panel(reduced)) {
                                tool = item; selection = 0; proxy.scrollTo(item, anchor: .center)
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: item.symbol).font(.body.weight(.medium))
                                Text(LocalizedStringKey(item.rawValue)).font(.caption2.weight(.medium))
                                    .lineLimit(1).minimumScaleFactor(0.72)
                            }
                            .frame(width: 56, height: 52)
                            .foregroundStyle(item == tool ? StudioColor.active : Color.primary)
                            .contentShape(Rectangle())
                        }.id(item).accessibilityAddTraits(item == tool ? .isSelected : [])
                    }
                }
            }.modifier(SoftCameraEdges())
        }.padding(.horizontal, 6).padding(.vertical, 2).modifier(FloatingSurface())
    }

    private var parameterTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(fields.enumerated()), id: \.element.id) { index, item in
                        Button {
                            end()
                            selection = index
                            withAnimation(StudioMotion.panel(reduced)) { proxy.scrollTo(item.id, anchor: .center) }
                        } label: {
                            Text(LocalizedStringKey(item.id)).font(.caption.weight(.medium))
                                .padding(.horizontal, 6)
                                .frame(minWidth: StudioMetrics.touch, minHeight: StudioMetrics.touch)
                                .foregroundStyle(index == selection ? StudioColor.active : Color.secondary)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottom) {
                                    if recipe[keyPath: item.path] != item.neutral {
                                        Circle().fill(StudioColor.active).frame(width: 4, height: 4).padding(.bottom, 4)
                                    }
                                }
                        }.id(item.id).accessibilityAddTraits(index == selection ? .isSelected : [])
                    }
                }
            }.modifier(SoftCameraEdges())
        }.id(tool)
    }
    private func ruler(_ item: DevelopParameter) -> some View {
        let binding = Binding<Double>(get: { recipe[keyPath: item.path] }, set: { update($0, for: item) })
        return ValueRuler(name: item.id, value: binding, range: item.range, neutral: item.neutral, increment: item.step,
                   display: item.display(binding.wrappedValue), began: begin, ended: end)
            .id(item.path)
    }

    @ViewBuilder private var toolOptions: some View {
        switch tool {
        case .looks:
            LookBrowser(selection: Binding(get: { recipe.look }, set: { next in
                change { value in
                    value.look = next
                    if value.strength == 0 { value.strength = 1 }
                }
            }), sample: source)
        case .crop: cropOptions
        case .curve: curveOptions
        case .mix: colorBands
        case .grading: gradeOptions
        case .local: Text("在照片上拖动圆心，再调整局部曝光").font(.caption).foregroundStyle(.secondary)
        case .portrait: Text("识别人脸和人物后应用").font(.caption).foregroundStyle(.secondary)
        case .light, .color, .detail: EmptyView()
        }
    }
    private var colorBands: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(GradeMap.centers.indices, id: \.self) { index in
                    Button { end(); band = index } label: {
                        Circle().fill(Color(hue: GradeMap.centers[index] / 360, saturation: 0.84, brightness: 0.95))
                            .frame(width: 22, height: 22)
                            .overlay { if band == index { Circle().strokeBorder(Color.white, lineWidth: 2).padding(-4) } }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(LocalizedStringKey(["红色", "橙色", "黄色", "绿色", "青色", "蓝色", "品红"][index]))
                    .accessibilityAddTraits(index == band ? .isSelected : [])
                }
            }
        }.modifier(SoftCameraEdges())
    }

    private var gradeOptions: some View {
        HStack(spacing: 12) {
            let grade = recipe.fine.grade
            Circle().fill(Color(hue: grade.shadowHue / 360, saturation: grade.shadowAmount, brightness: 0.48))
                .frame(width: 24, height: 24)
            Text("阴影").font(.caption)
            Spacer()
            Text("高光").font(.caption)
            Circle().fill(Color(hue: grade.highlightHue / 360, saturation: grade.highlightAmount, brightness: 0.95))
                .frame(width: 24, height: 24)
        }.padding(.horizontal).frame(height: 44)
    }

    private var cropOptions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    change { value in
                        value.turns = (value.turns + 1) % 4
                        let oldX = value.fine.cropX
                        value.fine.cropX = -value.fine.cropY; value.fine.cropY = oldX
                        let radial = value.fine.radialX
                        value.fine.radialX = 1 - value.fine.radialY; value.fine.radialY = radial
                    }
                } label: { StudioSymbol("rotate.right") }.accessibilityLabel("旋转")
                cropOption("原始", nil)
                cropOption("1∶1", 1)
                cropOption("4∶3", 0.75)
                cropOption("3∶2", 2.0 / 3)
                cropOption("16∶9", 9.0 / 16)
                cropOption("65∶24", 24.0 / 65)
            }
        }.modifier(SoftCameraEdges())
    }
    private func cropOption(_ title: LocalizedStringKey, _ ratio: CGFloat?) -> some View {
        Button { change { $0.ratio = ratio } } label: {
            Text(title).font(.caption.monospacedDigit()).foregroundStyle(ratio == recipe.ratio ? StudioColor.active : .secondary)
                .padding(.horizontal, 2).frame(minWidth: StudioMetrics.touch, minHeight: StudioMetrics.touch)
                .contentShape(Rectangle())
        }.accessibilityAddTraits(ratio == recipe.ratio ? .isSelected : [])
    }

    private var curveOptions: some View {
        HStack(spacing: 10) {
            let labels = ["RGB", "R", "G", "B"]
            Menu {
                ForEach(labels.indices, id: \.self) { i in
                    Button { end(); channel = i } label: {
                        if i == channel { Label(labels[i], systemImage: "checkmark") } else { Text(labels[i]) }
                    }
                }
            } label: { Label(labels[channel], systemImage: "chevron.down").studioReadout().frame(minWidth: 54, minHeight: 44) }
            curveGraph.frame(height: 68).padding(.vertical, 6)
        }
    }

    private var curveGraph: some View {
        let curve = recipe.fine.grade[curve: channel]
        return GeometryReader { geo in
            Canvas { context, size in
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height))
                line.addLine(to: CGPoint(x: size.width, y: 0))
                context.stroke(line, with: .color(.secondary.opacity(0.65)), style: .init(lineWidth: 1, dash: [3, 3]))
                var plot = Path()
                plot.move(to: CGPoint(x: 0, y: size.height))
                for i in 1...4 {
                    let value = Double(i) / 4
                    let point = CGPoint(x: value * size.width, y: (1 - curve.map(value)) * size.height)
                    plot.addLine(to: point)
                    if i < 4 {
                        let dot = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: dot), with: .color(i - 1 == selection ? StudioColor.active : Color.white))
                    }
                }
                context.stroke(plot, with: .color(.white), lineWidth: 1.2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let hit = Int((v.startLocation.x / max(1, geo.size.width) * 4).rounded()) - 1
                let index = curveDrag ?? min(2, max(0, hit))
                if curveDrag == nil { begin(); curveDrag = index; selection = index }
                let y = 1 - v.location.y / max(1, geo.size.height)
                let offset = Double(y) - Double(index + 1) / 4
                recipe[keyPath: fields[index].path] = min(0.12, max(-0.12, offset))
                comparing = false
            }.onEnded { _ in curveDrag = nil; end() })
        }
    }
}
