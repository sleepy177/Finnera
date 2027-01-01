import SwiftUI
import AVFoundation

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
        if let device, context.coordinator.monitoredDevice !== device {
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
