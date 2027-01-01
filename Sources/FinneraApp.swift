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
    case natural = "原色", ccd = "CCD", film = "胶片", cool = "冷白", warm = "暖调", mono = "黑白", soft = "柔光"
    static let context = CIContext()
    func render(_ data: Data, strength: Double = 1) -> Data? {
        guard self != .natural, strength > 0 else { return data }
        guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = raw.extent
        let amount = Float(min(max(strength, 0), 1))
        let color = CIFilter.colorControls()
        color.inputImage = raw
        let saturation: Float = self == .mono ? 0 : self == .ccd ? 0.78 : self == .film ? 0.86 : 0.96
        color.saturation = 1 + (saturation - 1) * amount
        color.contrast = 1 + (self == .ccd ? 0.18 : -0.07) * amount
        color.brightness = 0.015 * amount
        var result = color.outputImage ?? raw
        if self == .cool || self == .warm || self == .ccd || self == .film {
            let temp = CIFilter.temperatureAndTint()
            temp.inputImage = result
            temp.neutral = CIVector(x: 6500, y: 0)
            temp.targetNeutral = CIVector(x: 6500 + CGFloat(amount) * (self == .cool || self == .ccd ? 900 : -900), y: 0)
            result = temp.outputImage ?? result
        }
        if self == .film || self == .soft {
            let bloom = CIFilter.bloom()
            bloom.inputImage = result.clampedToExtent()
            bloom.radius = 12
            bloom.intensity = 0.22 * amount
            result = (bloom.outputImage ?? result).cropped(to: extent)
        }
        if self == .ccd || self == .film {
            let vignette = CIFilter.vignette()
            vignette.inputImage = result
            vignette.intensity = 0.45 * amount
            vignette.radius = 1.2
            result = vignette.outputImage ?? result
            if let noise = CIFilter.randomGenerator().outputImage?.cropped(to: extent) {
                let gray = noise.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                let grain = gray.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount) * 0.09)])
                result = grain.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: result]).cropped(to: extent)
            }
        }
        return context.jpegRepresentation(of: result.cropped(to: extent), colorSpace: CGColorSpaceCreateDeviceRGB())
    }
}

final class Camera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "finnera.capture")
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var look: Look = .natural
    private var strength: Double = 1
    @Published var original: Data?
    @Published var flash = false
    @Published var flashAvailable = false
    @Published var zoom: CGFloat = 1
    @Published var minZoom: CGFloat = 1
    @Published var maxZoom: CGFloat = 1
    @Published var stops: [CGFloat] = [1]
    private var zoomScale: CGFloat = 1
    private var zoomObservation: NSKeyValueObservation?
    private var lastZoomTick: CGFloat = 1
    private func configureZoom(_ device: AVCaptureDevice) {
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let scale: CGFloat = device.constituentDevices.first?.deviceType == .builtInUltraWideCamera ? (switches.first ?? 2) : 1
        zoomScale = scale
        let low = device.minAvailableVideoZoomFactor / scale
        let high = min(device.maxAvailableVideoZoomFactor / scale, 15)
        let marks = Array(Set(([low, 1, 2] + switches.map { $0 / scale }).filter { $0 >= low && $0 <= high })).sorted()
        if (try? device.lockForConfiguration()) != nil {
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
        guard ready, value.isFinite else { return }
        let target = min(max(value, minZoom), maxZoom)
        if let mark = stops.first(where: { abs(log(target / $0)) < 0.025 }), abs(log(lastZoomTick / mark)) > 0.025 {
            UISelectionFeedbackGenerator().selectionChanged()
            lastZoomTick = mark
        } else if abs(log(target / lastZoomTick)) > 0.08 { lastZoomTick = target }
        queue.async {
            guard let d = self.input?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                d.cancelVideoZoomRamp()
                let factor = min(max(target * self.zoomScale, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
                if animated { d.ramp(toVideoZoomFactor: factor, withRate: 6) }
                else { d.videoZoomFactor = factor }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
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
                    guard let device = [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera].compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first,
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                        DispatchQueue.main.async { self.message = "相机不可用" }; return
                    }
                    self.session.addInput(input); self.input = input
                    self.session.addOutput(self.output)
                    self.configureZoom(device)
                }
                self.session.startRunning()
                DispatchQueue.main.async { self.ready = true }
            }
        }
    }
    func stop() { queue.async { self.session.stopRunning(); DispatchQueue.main.async { self.ready = false } } }
    func capture(_ look: Look, strength: Double) {
        guard ready, !busy else { return }
        busy = true; message = ""
        let useFlash = flash
        queue.async {
            self.look = look; self.strength = strength
            let settings = AVCapturePhotoSettings()
            if useFlash && self.output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let original = photo.fileDataRepresentation()
        let data = original.flatMap { look.render($0, strength: strength) }
        DispatchQueue.main.async {
            self.busy = false
            if let data = data, error == nil { self.photo = data; self.original = original }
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
    @State private var pinchStart: CGFloat?
    @State private var dragStart: CGFloat?
    @State private var showDial = false
    @State private var strength = 1.0
    @State private var showOriginal = false
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session).ignoresSafeArea()
                .gesture(MagnificationGesture().onChanged { value in
                    if pinchStart == nil { pinchStart = camera.zoom }
                    camera.setZoom((pinchStart ?? 1) * value, animated: false)
                }.onEnded { _ in pinchStart = nil })
            VStack {
                HStack {
                    Text("Finnera").font(.headline)
                    if camera.flashAvailable {
                        Button { camera.flash.toggle() } label: { Image(systemName: camera.flash ? "bolt.fill" : "bolt.slash") }.modifier(CameraButton()).accessibilityLabel("闪光灯")
                    }
                    Spacer()
                    if camera.photo != nil {
                        Button { camera.save() } label: { Image(systemName: "square.and.arrow.down") }
                            .modifier(CameraButton()).accessibilityLabel("保存到相册").disabled(camera.busy)
                    }
                }.padding(16)
                Spacer()
                if !camera.message.isEmpty { Text(camera.message).padding(10).background(.regularMaterial, in: Capsule()) }
                if showDial {
                    ZStack {
                        Path { p in
                            for i in 0...40 {
                                let a = Double(i) / 40 * Double.pi * 0.8 + Double.pi * 1.1
                                let center = CGPoint(x: 140, y: 144)
                                let inner = CGFloat(i % 5 == 0 ? 118 : 125)
                                p.move(to: CGPoint(x: center.x + cos(a) * inner, y: center.y + sin(a) * inner))
                                p.addLine(to: CGPoint(x: center.x + cos(a) * 132, y: center.y + sin(a) * 132))
                            }
                        }.stroke(.white.opacity(0.75), lineWidth: 1)
                        VStack {
                            Text(String(format: "%.1f×", Double(camera.zoom))).font(.title2.monospacedDigit())
                            Text("左右滑动变焦").font(.caption)
                        }
                    }.frame(width: 280, height: 100)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        if dragStart == nil { dragStart = camera.zoom }
                        camera.setZoom((dragStart ?? 1) * exp(-v.translation.width / 150), animated: false)
                    }.onEnded { _ in dragStart = nil })
                    .accessibilityAdjustableAction { direction in
                        camera.setZoom(camera.zoom * (direction == .increment ? 1.1 : 1 / 1.1), animated: true)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(camera.stops, id: \.self) { mark in
                        Button { camera.setZoom(mark, animated: true) } label: {
                            Text(String(format: "%g×", Double(mark))).font(.caption.monospacedDigit()).frame(minWidth: 44, minHeight: 44)
                        }.buttonStyle(.plain)
                        .foregroundColor(abs(log(camera.zoom / mark)) < 0.06 ? .yellow : .white)
                    }
                    Button { withAnimation(.spring()) { showDial.toggle() } } label: {
                        Image(systemName: "dial.min").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("变焦刻度盘")
                }.padding(4).modifier(FloatingSurface())
                if look != .natural { Slider(value: $strength, in: 0...1).tint(.white).accessibilityLabel("滤镜强度").padding(.horizontal, 20) }
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) {
                    ForEach(Look.allCases, id: \.self) { item in
                        Button { look = item } label: {
                            Text(item.rawValue).font(.subheadline.weight(look == item ? .bold : .regular))
                        }.modifier(CameraButton())
                    }
                }.padding(4) }
                HStack {
                    if let data = showOriginal ? camera.original : camera.photo, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 12)).onTapGesture { showOriginal.toggle() }.accessibilityLabel("切换原图对比")
                    } else { Color.clear.frame(width: 44, height: 44) }
                    Spacer()
                    Button { camera.capture(look, strength: strength) } label: {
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
