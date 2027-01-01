import SwiftUI
import AVFoundation
import Photos
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

@main struct FinneraApp: App {
    var body: some Scene { WindowGroup { CameraScreen() } }
}

enum Look: String, CaseIterable {
    case natural = "原色", ccd = "CCD", film = "胶片"
    func render(_ data: Data) -> Data? {
        guard self != .natural else { return data }
        guard let input = CIImage(data: data) else { return nil }
        let color = CIFilter.colorControls()
        color.inputImage = input
        color.saturation = self == .ccd ? 0.82 : 0.9
        color.contrast = self == .ccd ? 1.18 : 0.94
        color.brightness = self == .ccd ? 0.025 : 0.01
        guard let output = color.outputImage else { return nil }
        return CIContext().jpegRepresentation(of: output, colorSpace: CGColorSpaceCreateDeviceRGB())
    }
}

final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "finnera.capture")
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var look: Look = .natural
    @Published var ready = false
    @Published var busy = false
    @Published var message = ""
    @Published var photo: Data?
    func start() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else { DispatchQueue.main.async { self.message = "请在设置中允许相机权限" }; return }
            self.queue.async {
                if self.input == nil {
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo
                    defer { self.session.commitConfiguration() }
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                        DispatchQueue.main.async { self.message = "相机不可用" }; return
                    }
                    self.session.addInput(input); self.input = input
                    self.session.addOutput(self.output)
                }
                self.session.startRunning()
                DispatchQueue.main.async { self.ready = true }
            }
        }
    }
    func stop() { queue.async { self.session.stopRunning(); DispatchQueue.main.async { self.ready = false } } }
    func capture(_ look: Look) {
        guard ready, !busy else { return }
        busy = true; message = ""
        queue.async {
            self.look = look
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation().flatMap { look.render($0) }
        DispatchQueue.main.async {
            self.busy = false
            if let data = data, error == nil { self.photo = data }
            else { self.message = error?.localizedDescription ?? "照片处理失败" }
        }
    }
    func save() {
        guard let data = photo, !busy else { return }
        busy = true
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.busy = false; self.message = "请在设置中允许添加照片" }; return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = success ? "已保存到相册" : (error?.localizedDescription ?? "保存失败")
                    if success { UINotificationFeedbackGenerator().notificationOccurred(.success) }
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
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ view: PreviewView, context: Context) {}
}

struct CameraScreen: View {
    @StateObject private var camera = Camera()
    @State private var look = Look.natural
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session).ignoresSafeArea()
            VStack {
                HStack {
                    Text("Finnera").font(.headline)
                    Spacer()
                    if camera.photo != nil {
                        Button { camera.save() } label: { Image(systemName: "square.and.arrow.down") }
                            .modifier(CameraButton()).accessibilityLabel("保存到相册").disabled(camera.busy)
                    }
                }.padding(16)
                Spacer()
                if !camera.message.isEmpty { Text(camera.message).padding(10).background(.regularMaterial, in: Capsule()) }
                HStack(spacing: 12) {
                    ForEach(Look.allCases, id: \.self) { item in
                        Button { look = item } label: {
                            Text(item.rawValue).font(.subheadline.weight(look == item ? .bold : .regular))
                        }.modifier(CameraButton())
                    }
                }
                HStack {
                    if let data = camera.photo, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else { Color.clear.frame(width: 44, height: 44) }
                    Spacer()
                    Button { camera.capture(look) } label: {
                        Circle().fill(.white).frame(width: 62, height: 62).padding(5).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    }.buttonStyle(.plain).disabled(!camera.ready || camera.busy).accessibilityLabel("拍照")
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }.padding(12).modifier(FloatingSurface())
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }.preferredColorScheme(.dark).onAppear { camera.start() }.onDisappear { camera.stop() }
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
