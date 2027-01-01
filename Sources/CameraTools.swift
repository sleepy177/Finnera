import SwiftUI
import AVFoundation

struct ManualTools: View {
    @ObservedObject var camera: Camera
    var close: () -> Void
    private enum Control: String, CaseIterable {
        case bias = "曝光", iso = "ISO", time = "快门", focus = "对焦", balance = "色温", tint = "色调"
        case aids = "监看", skin = "自然美肤", blur = "软件虚化"
    }
    @State private var field = Control.bias
    @State private var dragging = false
    private var available: [Control] {
        Control.allCases.filter {
            switch $0 {
            case .bias: return camera.maxBias > camera.minBias
            case .iso, .time: return camera.manualSupported && camera.stack == .single
            case .focus: return camera.focusSupported
            case .balance, .tint: return camera.whiteBalanceSupported
            case .aids: return camera.dataVideo
            case .skin, .blur: return camera.dataVideo && !camera.liveEnabled
            }
        }
    }
    private var current: Control? { available.contains(field) ? field : available.first }
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text("专业参数").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Button("自动") { camera.resetPro() }.font(.caption.bold())
                    .frame(minWidth: StudioMetrics.touch, minHeight: StudioMetrics.touch)
                    .accessibilityLabel("恢复自动参数")
                Button(action: close) { StudioSymbol("xmark") }.accessibilityLabel("关闭")
            }
            if let current {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(available, id: \.self) { item in
                            Button { field = item } label: {
                                Text(LocalizedStringKey(item.rawValue)).font(.caption.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: StudioMetrics.touch, minHeight: StudioMetrics.touch)
                                    .foregroundStyle(item == current ? StudioColor.active : Color.secondary)
                                    .contentShape(Rectangle())
                            }.accessibilityAddTraits(item == current ? .isSelected : [])
                        }
                    }
                }.modifier(SoftCameraEdges())
                editor(current).id(current)
            } else {
                Text("当前镜头没有可调参数").font(.caption)
            }
        }.buttonStyle(.plain).task {
            while !Task.isCancelled {
                if !dragging { camera.readMeter() }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { break }
            }
        }
    }
    private func ruler(_ field: Control, value: Double, range: ClosedRange<Double>, neutral: Double,
                       step: Double, label: String, action: @escaping (Double) -> Void) -> some View {
        ValueRuler(name: field.rawValue, value: Binding(get: { value }, set: action),
                   range: range, neutral: neutral, increment: step, display: label,
                   began: { dragging = true }, ended: { dragging = false })
    }

    @ViewBuilder private func editor(_ key: Control) -> some View {
        switch key {
        case .bias:
            if camera.manualExposure {
                Button("恢复自动曝光") { camera.manualExposure = false; camera.applyExposure() }
                    .frame(minHeight: StudioMetrics.touch)
            } else {
                ruler(key, value: Double(camera.exposureBias), range: Double(camera.minBias)...Double(camera.maxBias),
                      neutral: 0, step: 0.1, label: String(format: "EV  %+.1f", camera.exposureBias)) {
                    camera.applyBias(Float($0))
                }
            }
        case .iso:
            let lower = log2(max(1, Double(camera.minISO)))
            let upper = max(lower, log2(max(1, Double(camera.maxISO))))
            ruler(key, value: log2(max(1, Double(camera.iso))), range: lower...upper, neutral: lower, step: 1.0 / 3,
                  label: String(format: "ISO  %.0f", camera.iso)) {
                camera.manualExposure = true; camera.iso = Float(exp2($0)); camera.applyExposure()
            }
        case .time:
            let lower = log2(max(0.000001, camera.minShutter)), upper = log2(max(camera.maxShutter, 0.000001))
            let seconds = max(0.000001, camera.shutter)
            let label = seconds < 0.5 ? String(format: "1/%.0f s", 1 / seconds) : String(format: "%.2f s", seconds)
            ruler(key, value: log2(seconds), range: lower...max(lower, upper), neutral: log2(1.0 / 60),
                  step: 1.0 / 3, label: label) {
                camera.manualExposure = true; camera.shutter = exp2($0); camera.applyExposure()
            }
        case .focus:
            ruler(key, value: Double(camera.focus), range: 0...1, neutral: 0.5, step: 0.01,
                  label: String(format: "%@  %.2f", camera.manualFocus ? "MF" : "AF", camera.focus)) {
                camera.applyFocus(Float($0))
            }
            Button("恢复自动对焦") { camera.autoFocus() }.font(.caption).frame(minHeight: StudioMetrics.touch)
        case .balance, .tint:
            let temperature = key == .balance
            ruler(key, value: Double(temperature ? camera.temperature : camera.tint),
                  range: temperature ? 2500...10000 : -100...100, neutral: temperature ? 6500 : 0,
                  step: temperature ? 50 : 1,
                  label: temperature ? String(format: "%.0f K", camera.temperature) : String(format: "%+.1f", camera.tint)) {
                camera.manualWhiteBalance = true
                if temperature { camera.temperature = Float($0) } else { camera.tint = Float($0) }
                camera.applyWhiteBalance()
            }
            Button("自动白平衡") { camera.manualWhiteBalance = false; camera.applyWhiteBalance() }
                .font(.caption).frame(minHeight: StudioMetrics.touch)
        case .aids:
            HStack {
                assist("高光警示", enabled: $camera.monitoring.clipping)
                assist("峰值对焦", enabled: $camera.monitoring.peaking)
            }
        case .skin, .blur:
            let value = key == .skin ? camera.portrait.skin : camera.portrait.blur
            ruler(key, value: value, range: 0...1, neutral: 0, step: 0.02, label: "\(Int(value * 100))%") {
                if key == .skin { camera.portrait.skin = $0 } else { camera.portrait.blur = $0 }
            }
            Button("关闭人像处理") { camera.portrait = PortraitSettings() }
                .font(.caption).frame(minHeight: StudioMetrics.touch)
        }
    }
    private func assist(_ title: LocalizedStringKey, enabled: Binding<Bool>) -> some View {
        Button { enabled.wrappedValue.toggle() } label: {
            Label(title, systemImage: enabled.wrappedValue ? "checkmark.circle.fill" : "circle")
                .font(.caption).frame(maxWidth: .infinity, minHeight: StudioMetrics.touch)
                .foregroundStyle(enabled.wrappedValue ? StudioColor.active : Color.primary)
        }.accessibilityAddTraits(enabled.wrappedValue ? .isSelected : [])
    }
}

struct ZoomRuler: View {
    @ObservedObject var camera: Camera
    let close: () -> Void
    @State private var start: CGFloat?
    @State private var fine = false
    private var model: ZoomScale { camera.zoomScaleModel }
    var body: some View {
        HStack(spacing: 2) {
            Button { fine.toggle() } label: {
                StudioSymbol("scope").foregroundStyle(fine ? StudioColor.active : Color.primary)
            }.accessibilityLabel("精细变焦").accessibilityAddTraits(fine ? .isSelected : [])
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(String(format: "%.2f×", Double(camera.zoom))).studioReadout()
                    if camera.baseFocal > 0 {
                        Text(String(format: "≈%.0f mm", Double(camera.baseFocal * camera.zoom))).studioReadout()
                    }
                    Text(model.isBoundary(camera.zoom) ? "镜头节点" : model.isSensorCrop(camera.zoom) ? "传感器裁切" : "数码裁切")
                        .font(.caption2).foregroundStyle(.secondary)
                }.lineLimit(1).minimumScaleFactor(0.75)
                scale.frame(height: 40)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { event in
                if start == nil { start = camera.zoom }
                camera.setZoom(model.drag(from: start ?? camera.zoom, horizontal: event.translation.width, fine: fine), animated: false)
            }.onEnded { value in
                let next = model.drag(from: start ?? camera.zoom, horizontal: value.translation.width, fine: fine)
                camera.setZoom(fine ? next : model.snapped(next), animated: true)
                start = nil
            })
            .accessibilityElement(children: .ignore).accessibilityLabel("变焦刻度盘")
            .accessibilityValue(String(format: "%.2f×", Double(camera.zoom)))
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = fine ? 1.01 : 1.1
                camera.setZoom(camera.zoom * (direction == .increment ? step : 1 / step), animated: true)
            }
            Button(action: close) { StudioSymbol("xmark") }.accessibilityLabel("关闭")
        }.buttonStyle(.plain)
    }
    private var scale: some View {
        Canvas { context, size in
            let center = size.width / 2
            let unit: CGFloat = fine ? 540 : 160
            let density: CGFloat = fine ? 0.01 : 0.035
            var ticks = Path()
            let current = max(model.lower, camera.zoom)
            let first = Int(floor(log(current / model.lower) / density))
            for i in max(0, first - 70)...max(0, first + 70) {
                let value = model.lower * exp(CGFloat(i) * density)
                let x = center + unit * log(value / current)
                guard value <= model.upper, x >= 0, x <= size.width else { continue }
                ticks.move(to: CGPoint(x: x, y: 4))
                ticks.addLine(to: CGPoint(x: x, y: i % 5 == 0 ? 20 : 12))
            }
            context.stroke(ticks, with: .color(.secondary), lineWidth: 1)
            var last: CGFloat = -32
            for mark in model.stops {
                let x = center + unit * log(mark / current)
                guard x > 12, x < size.width - 12, x - last > 30 else { continue }
                context.draw(Text(String(format: "%g", Double(mark))).font(.caption2.monospacedDigit()),
                             at: CGPoint(x: x, y: 30))
                last = x
            }
            context.fill(Path(CGRect(x: center - 1, y: 0, width: 2, height: 22)), with: .color(StudioColor.active))
        }.allowsHitTesting(false)
    }
}
