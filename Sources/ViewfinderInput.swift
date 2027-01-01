import SwiftUI
import AVFoundation

/// This view fills only the free space BETWEEN the controls. The full-screen
/// preview layer is display-only. Convert from this smaller view into the
/// real preview layer so cropped viewfinders and rotation stay aligned.
struct ViewfinderInput: UIViewRepresentable {
    let camera: Camera
    let changeMode: (Bool) -> Void

    func makeUIView(context: Context) -> GestureSurface {
        GestureSurface(frame: .zero)
    }
    func updateUIView(_ view: GestureSurface, context: Context) {
        view.camera = camera
        view.changeMode = changeMode
    }

    final class GestureSurface: UIView {
        weak var camera: Camera?
        var changeMode: ((Bool) -> Void)?
        private var initialZoom: CGFloat = 1
        private var initialBias: Float = 0
        private var horizontal = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            let tap = UITapGestureRecognizer(target: self, action: #selector(focus(_:)))
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(lock(_:)))
            let swipe = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:)))
            swipe.maximumNumberOfTouches = 1
            tap.require(toFail: hold)
            tap.require(toFail: swipe)
            [tap, hold, swipe, pinch].forEach { addGestureRecognizer($0) }
        }
        required init?(coder: NSCoder) { nil }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard bounds.contains(point), let camera, camera.ready, !camera.switching,
                  let preview = camera.previewView, preview.window === window else { return false }
            return preview.bounds.contains(convert(point, to: preview))
        }
        private func meter(_ gesture: UIGestureRecognizer, lock: Bool) {
            guard let camera, let preview = camera.previewView else { return }
            let position = gesture.location(in: preview)
            guard preview.bounds.contains(position) else { return }
            let point = preview.preview.captureDevicePointConverted(fromLayerPoint: position)
            camera.showFocus(position)
            if lock { camera.lockAt(point) } else { camera.focusAt(point) }
        }
        @objc private func focus(_ gesture: UITapGestureRecognizer) { meter(gesture, lock: false) }
        @objc private func lock(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { meter(gesture, lock: true) }
        }
        @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
            guard let camera else { return }
            if gesture.state == .began { initialZoom = camera.zoom }
            if gesture.state == .changed {
                let scale = max(0.01, gesture.scale)
                let target = initialZoom * exp(log(scale) * 0.82)
                camera.setZoom(target, animated: false)
            }
        }
        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            guard let camera else { return }
            let delta = gesture.translation(in: self)
            if gesture.state == .began {
                initialBias = camera.exposureBias
                horizontal = abs(delta.x) > abs(delta.y)
            }
            if horizontal {
                if gesture.state == .ended && abs(delta.x) > 55 { changeMode?(delta.x < 0) }
            } else if gesture.state == .changed && !camera.manualExposure && !camera.locked {
                camera.applyBias(min(camera.maxBias, max(camera.minBias, initialBias - Float(delta.y / 75))))
            }
        }
    }
}

struct CameraTool: ViewModifier {
    var selected = false
    func body(content: Content) -> some View {
        content.buttonStyle(.plain).font(.system(size: 18, weight: .medium))
            .foregroundColor(selected ? .yellow : .white).tint(selected ? .yellow : .white)
            .frame(width: 44, height: 44)
            .modifier(FloatingSurface())
            .contentShape(Circle())
    }
}

struct CameraMenuStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 16, *) { content.menuStyle(.button) }
        else { content }
    }
}

/// Only the unobstructed part of the camera screen accepts inset gestures.
struct DualInput: UIViewRepresentable {
    @ObservedObject var bridge: DualCaptureBridge
    func makeUIView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateUIView(_ view: Surface, context: Context) {
        view.bridge = bridge
        view.setNeedsLayout()
    }

    final class Surface: UIView {
        weak var bridge: DualCaptureBridge?
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            let drag = UIPanGestureRecognizer(target: self, action: #selector(moveInset(_:)))
            drag.maximumNumberOfTouches = 1
            addGestureRecognizer(drag)
            addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
            let swap = UITapGestureRecognizer(target: self, action: #selector(exchange))
            swap.numberOfTapsRequired = 2
            addGestureRecognizer(swap)
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let target = bridge?.view, window != nil, target.window === window else { return }
            target.setInteractionArea(convert(bounds, to: target))
        }
        private var pinchTarget: DualPinchTarget?
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.contains(point) && bridge?.ready == true
        }
        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let target = bridge?.view else { return false }
            let location = gesture.location(in: target)
            if gesture is UIPanGestureRecognizer {
                return target.pinchTarget(at: location) == .insetSize
            }
            if gesture is UITapGestureRecognizer { return target.containsInset(location) }
            return true
        }
        @objc private func moveInset(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .changed else { return }
            bridge?.view?.moveInset(gesture.translation(in: self))
            gesture.setTranslation(.zero, in: self)
        }
        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let view = bridge?.view else { return }
            if gesture.state == .began {
                pinchTarget = view.pinchTarget(at: gesture.location(in: view))
            }
            guard gesture.state == .changed || gesture.state == .began, let pinchTarget else { return }
            if pinchTarget == .insetSize { view.resizeInset(gesture.scale) }
            else { view.zoomLens(pinchTarget, by: gesture.scale) }
            gesture.scale = 1
        }
        @objc private func exchange() { bridge?.view?.swapCameras() }
    }
}
