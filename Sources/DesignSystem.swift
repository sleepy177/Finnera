import SwiftUI

enum StudioColor {
    static let backdrop = Color.black
    static let camera = Color.white
    static let active = Color(red: 1, green: 0.79, blue: 0.31)
    static let recording = Color.red
    static let focus = active
    static let warning = Color.orange
}

enum StudioMotion {
    static func panel(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.89)
    }
    static func transition(reduced: Bool, edge: Edge) -> AnyTransition {
        reduced ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}

struct SoftCameraEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom]) }
        else { content }
    }
}

struct CameraGlassGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: StudioMetrics.gap) { content }
        } else { content }
    }
}

struct StudioSurface<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ViewBuilder func body(content: Content) -> some View {
        if opaque { content.background(Color(uiColor: .secondarySystemBackground), in: shape) }
        else if #available(iOS 26, *) { content.glassEffect(.regular, in: shape) }
        else { content.background(.regularMaterial, in: shape) }
    }
}

struct CameraButton: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
        } else {
            content.buttonStyle(.plain).padding(.horizontal, StudioMetrics.margin)
                .frame(minHeight: StudioMetrics.touch).modifier(FloatingSurface())
        }
    }
}

struct FloatingSurface: ViewModifier {
    func body(content: Content) -> some View { content.modifier(StudioSurface(shape: Capsule())) }
}

struct PaletteSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(StudioSurface(shape: RoundedRectangle(cornerRadius: StudioMetrics.panelRadius, style: .continuous)))
    }
}

struct CameraTool: ViewModifier {
    var selected = false
    func body(content: Content) -> some View {
        content.buttonStyle(.plain).font(.system(size: 18, weight: .medium))
            .foregroundStyle(selected ? StudioColor.active : StudioColor.camera)
            .tint(selected ? StudioColor.active : StudioColor.camera)
            .frame(width: StudioMetrics.touch, height: StudioMetrics.touch)
            .modifier(StudioSurface(shape: Circle()))
            .contentShape(Circle())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ShutterMotion: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(StudioMotion.panel(reduced), value: configuration.isPressed)
    }
}

struct StudioSymbol: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium))
            .frame(width: StudioMetrics.touch, height: StudioMetrics.touch)
            .contentShape(Rectangle())
    }
}

extension View {
    func placed(in rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
    func studioReadout() -> some View {
        font(.system(.caption, design: .monospaced).weight(.medium)).monospacedDigit()
    }
    @ViewBuilder func studioSource(_ id: String, in space: Namespace.ID, reduced: Bool) -> some View {
        if #available(iOS 18, *), !reduced { matchedTransitionSource(id: id, in: space) }
        else { self }
    }
    @ViewBuilder func studioDestination(_ id: String, in space: Namespace.ID, reduced: Bool) -> some View {
        if #available(iOS 18, *), !reduced { navigationTransition(.zoom(sourceID: id, in: space)) }
        else { self }
    }
}

/// A complete press is an accessibility action, even when the visual is only a narrow scale.
struct ValueRuler: View {
    let name: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var neutral: Double
    var increment: Double
    var display: String
    var began: () -> Void = {}
    var ended: () -> Void = {}
    @State private var start: Double?
    private func clamp(_ x: Double) -> Double { min(range.upperBound, max(range.lowerBound, x)) }
    private func discrete(_ next: Double) {
        began(); value = clamp(next); ended()
        Feedback.selection()
    }
    var body: some View {
        HStack(spacing: 4) {
            Button { discrete(value - increment) } label: { StudioSymbol("minus") }
                .disabled(value <= range.lowerBound).accessibilityLabel("减小")
            VStack(spacing: 2) {
                Text(display).studioReadout().lineLimit(1)
                Canvas { context, size in
                    let span = max(0.0001, range.upperBound - range.lowerBound)
                    let fraction = (value - range.lowerBound) / span
                    var marks = Path()
                    for i in 0...80 {
                        let x = size.width / 2 + (Double(i) / 80 - fraction) * size.width * 2
                        guard x >= 0, x <= size.width else { continue }
                        marks.move(to: CGPoint(x: x, y: 4))
                        marks.addLine(to: CGPoint(x: x, y: i % 5 == 0 ? 22 : 14))
                    }
                    context.stroke(marks, with: .color(.secondary), lineWidth: 1)
                    context.fill(Path(CGRect(x: size.width / 2 - 1, y: 0, width: 2, height: 26)), with: .color(StudioColor.active))
                }.frame(height: 26).allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, minHeight: StudioMetrics.touch).contentShape(Rectangle())
            .onTapGesture(count: 2) { discrete(neutral) }
            .gesture(DragGesture(minimumDistance: 3).onChanged { event in
                if start == nil { began(); start = value }
                let span = range.upperBound - range.lowerBound
                let next = clamp((start ?? value) - event.translation.width / 420 * span)
                value = abs(next - neutral) < span / 500 ? neutral : next
            }.onEnded { _ in if start != nil { start = nil; ended() } })
            .onDisappear { if start != nil { start = nil; ended() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LocalizedStringKey(name))
            .accessibilityValue(display)
            .accessibilityAdjustableAction { direction in discrete(value + (direction == .increment ? increment : -increment)) }
            Button { discrete(value + increment) } label: { StudioSymbol("plus") }
                .disabled(value >= range.upperBound).accessibilityLabel("增大")
        }.buttonStyle(.plain)
    }
}
