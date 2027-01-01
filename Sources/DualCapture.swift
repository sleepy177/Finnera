import SwiftUI
import AVFoundation
import CoreImage

final class DualCaptureBridge: ObservableObject {
    weak var view: DualPreviewView?
    @Published var lookSample: LookSample?
    @Published var paused = false
    @Published var elapsed = 0
    @Published var ready = false
    @Published var recording = false
    @Published var busy = false
}
final class DualPreviewView: UIView, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    weak var bridge: DualCaptureBridge?
    var onPhoto: ((Data) -> Void)?
    var onMovie: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    private let rearOutput = AVCaptureVideoDataOutput(), frontOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioConnected = false
    private let ci = CIContext()
    private var rearFrame: CIImage?, frontFrame: CIImage?
    private var primary = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var grade = Recipe()
    private var lastDraw: CFTimeInterval = 0
    private var sampleRequested = false
    func samplePalette() {
        bridge?.lookSample = nil
        work.async { self.sampleRequested = true }
    }
    private let delivery = DispatchSemaphore(value: 1)
    private let gradedLayer = CALayer()
    private var latestGrade = Recipe()
    private var split = false
    private var orientation: AVCaptureVideoOrientation?
    func apply(_ recipe: Recipe, split: Bool) {
        if self.split != split { self.split = split; setNeedsLayout() }
        if latestGrade != recipe {
            latestGrade = recipe
            gradedLayer.contents = nil
            work.async { self.grade = recipe }
        }
    }
    private var composition = CGRect(x: 0.64, y: 0.1, width: 0.32, height: 0.24)
    private var frontMain = false
    private var canvasAspect: CGFloat = 9.0 / 16.0
    private var writer: MovieRecorder?
    private var movieURL: URL?
    func pause() {
        guard let bridge, bridge.recording, !bridge.busy else { return }
        bridge.paused.toggle()
        let paused = bridge.paused
        work.async { self.writer?.paused = paused }
    }
    private func fit(_ image: CIImage, into rect: CGRect) -> CIImage {
        let e = image.extent
        let scale = max(rect.width / e.width, rect.height / e.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(by: CGAffineTransform(translationX: rect.midX - scaled.extent.midX, y: rect.midY - scaled.extent.midY)).cropped(to: rect)
    }
    private func composite(size: CGSize, baseOnly: Bool = false) -> CIImage? {
        guard let rear = rearFrame, let front = frontFrame, abs(rearTime - frontTime) < 0.35 else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        let inset = CGRect(x: composition.minX * size.width, y: (1 - composition.maxY) * size.height, width: composition.width * size.width, height: composition.height * size.height)
        let main = CGRect(x: primary.minX * size.width, y: (1 - primary.maxY) * size.height,
                          width: primary.width * size.width, height: primary.height * size.height)
        let combined = fit(frontMain ? rear : front, into: inset)
            .composited(over: fit(frontMain ? front : rear, into: main)).cropped(to: bounds)
        if baseOnly { return combined }
        return grade.look.process(combined, strength: grade.strength, tone: grade.tone, chroma: grade.chroma)
    }
    private func outputSize() -> CGSize {
        let w = canvasAspect >= 1 ? 1280 : 720
        let h = max(2, Int((CGFloat(w) / max(0.3, canvasAspect)) / 2) * 2)
        return CGSize(width: w, height: h)
    }
    func takePhoto() {
        bridge?.busy = true
        work.async {
            guard let image = self.composite(size: self.outputSize()), let data = self.ci.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) else { DispatchQueue.main.async { self.bridge?.busy = false; self.onError?("双摄画面尚未就绪") }; return }
            DispatchQueue.main.async { self.bridge?.busy = false; self.onPhoto?(data) }
        }
    }
    func toggleMovie(hevc: Bool) {
        bridge?.busy = true
        if bridge?.recording == false && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.toggleMovie(hevc: hevc) } }; return
        }
        work.async {
            if self.writer != nil { self.finishMovie(); return }
            guard !self.stopped && !self.failed else { DispatchQueue.main.async { self.bridge?.busy = false }; return }
            do {
                let url = try MediaStore.newMovie(dual: true)
                guard self.session.isRunning else { throw MovieRecorder.Failure.empty }
                if !self.audioConnected && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { self.connectAudio() }
                let sound = self.audioConnected && self.audioOutput.connection(with: .audio)?.isActive == true
                self.writer = try MovieRecorder(url: url, hevc: hevc, sound: sound)
                self.movieURL = url
                DispatchQueue.main.async {
                    self.bridge?.elapsed = 0; self.bridge?.paused = false
                    self.bridge?.recording = true; self.bridge?.busy = false
                    if !sound { self.onError?("麦克风不可用，正在静音录像") }
                }
            } catch { DispatchQueue.main.async { self.bridge?.busy = false; self.onError?(error.localizedDescription) } }
        }
    }
    private func finishMovie(_ failure: Error? = nil) {
        guard let writer, let url = movieURL else { return }
        self.writer = nil; movieURL = nil
        DispatchQueue.main.async { self.bridge?.busy = true }
        writer.finish { error in
            DispatchQueue.main.async {
                self.bridge?.recording = false; self.bridge?.busy = false; self.bridge?.paused = false
                if let error {
                    if FileManager.default.fileExists(atPath: url.path) { self.onMovie?(url) }
                    self.onError?((failure ?? error).localizedDescription + " · 请检查录像草稿")
                } else {
                    self.onMovie?(url)
                    if let failure { self.onError?(failure.localizedDescription) }
                }
            }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            do { try writer?.appendAudio(sampleBuffer) } catch { finishMovie(error) }
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard !stopped, !failed, !suspended else { return }
        let now = CACurrentMediaTime()
        display(sampleBuffer, rearCamera: output === rearOutput)
        if output === rearOutput { rearFrame = image; rearTime = now }
        else { frontFrame = image; frontTime = now }
        guard rearFrame != nil, frontFrame != nil else { return }
        if !streaming {
            streaming = true
            DispatchQueue.main.async {
                guard self.bridge?.view === self else { return }
                self.status.text = nil
                self.bridge?.ready = true
            }
        }
        guard output === rearOutput else { return }
        if sampleRequested, let tile = composite(size: CGSize(width: 180, height: 180 / canvasAspect), baseOnly: true) {
            sampleRequested = false
            if let bitmap = ci.createCGImage(tile, from: tile.extent) {
                DispatchQueue.main.async { self.bridge?.lookSample = LookSample(image: bitmap) }
            }
        }
        let settings = grade
        if settings != Recipe(), now - lastDraw > 1.0 / 20, delivery.wait(timeout: .now()) == .success {
            lastDraw = now
            let size = outputSize()
            let image = composite(size: CGSize(width: size.width / 2, height: size.height / 2))
            let preview = image.flatMap { ci.createCGImage($0, from: $0.extent) }
            DispatchQueue.main.async {
                if self.latestGrade == settings {
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    self.gradedLayer.contents = preview
                    CATransaction.commit()
                }
                self.delivery.signal()
            }
        }
        guard let writer, !writer.paused, let composite = composite(size: outputSize()) else { return }
        do {
            let previous = Int(writer.elapsed)
            try writer.append(composite, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), context: ci)
            let seconds = Int(writer.elapsed)
            if previous != seconds { DispatchQueue.main.async { self.bridge?.elapsed = seconds } }
        } catch { finishMovie(error) }
    }

    private let session = AVCaptureMultiCamSession()
    private let work = DispatchQueue(label: "finnera.multicam")
    // Display the exact two capture streams, avoiding extra preview connections.
    private let rear = AVSampleBufferDisplayLayer()
    private let front = AVSampleBufferDisplayLayer()

    private func display(_ sample: CMSampleBuffer, rearCamera: Bool) {
        let renderer = (rearCamera ? rear : front).sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        if renderer.isReadyForMoreMediaData { renderer.enqueue(sample) }
    }
    private let status = UILabel()
    private var rearTime = 0.0, frontTime = 0.0
    private var devices: DualDevices?
    private var suspended = false
    private var streaming = false
    private var stopped = false
    private var failed = false
    private var watchdog: DispatchSourceTimer?
    private var configured = false
    private var swapped = false
    var onFailure: (() -> Void)?
    private var insetAnchor = CGPoint(x: 1, y: 0)
    private var insetScale: CGFloat = 1
    private var interactionArea = CGRect.zero

    func setInteractionArea(_ area: CGRect) {
        guard area.width > 0, area.height > 0, area != interactionArea else { return }
        interactionArea = area
        setNeedsLayout()
    }
    private var insetBounds: CGRect {
        let available = interactionArea.intersection(bounds)
        if available.isEmpty { return bounds.inset(by: safeAreaInsets) }
        return available.insetBy(dx: min(4, available.width / 4), dy: min(4, available.height / 4))
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        rear.videoGravity = .resizeAspectFill; front.videoGravity = .resizeAspectFill
        layer.addSublayer(rear); layer.addSublayer(front); layer.addSublayer(gradedLayer)
        rear.masksToBounds = true; front.masksToBounds = true; front.cornerRadius = 16
        status.text = NSLocalizedString("正在连接双摄…", comment: "")
        status.textColor = .white; status.textAlignment = .center; status.numberOfLines = 0
        addSubview(status)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 && bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        gradedLayer.frame = bounds
        let main = swapped ? front : rear, inset = swapped ? rear : front
        main.frame = bounds; main.cornerRadius = 0
        inset.cornerRadius = 16; inset.masksToBounds = true
        layer.insertSublayer(inset, above: main)
        inset.frame = Framing.inset(in: insetBounds, anchor: insetAnchor, scale: insetScale,
                                    landscape: bounds.width > bounds.height)
        if split {
            let edge: CGRectEdge = bounds.width > bounds.height ? .minXEdge : .minYEdge
            let pair = bounds.divided(atDistance: (edge == .minXEdge ? bounds.width : bounds.height) / 2, from: edge)
            main.frame = pair.slice; inset.frame = pair.remainder; inset.cornerRadius = 0
        }
        status.frame = bounds.insetBy(dx: 24, dy: 24)
        let normalized = CGAffineTransform(scaleX: 1 / bounds.width, y: 1 / bounds.height)
        let rect = inset.frame.applying(normalized), full = main.frame.applying(normalized)
        let swap = swapped, aspect = bounds.width / bounds.height
        let direction = window?.windowScene?.interfaceOrientation ?? .portrait
        let desired = AVCaptureVideoOrientation(rawValue: direction.rawValue) ?? .portrait
        work.async {
            self.composition = rect; self.primary = full; self.frontMain = swap; self.canvasAspect = aspect
            self.orient(desired)
        }
    }
    private func orient(_ angle: AVCaptureVideoOrientation) {
        guard configured, orientation != angle else { return }
        for c in session.connections where c.isVideoOrientationSupported { c.videoOrientation = angle }
        orientation = angle
        rearFrame = nil; frontFrame = nil
        rearTime = CACurrentMediaTime(); frontTime = rearTime
    }
    func containsInset(_ point: CGPoint) -> Bool {
        (swapped ? rear : front).frame.contains(point)
    }
    func pinchTarget(at point: CGPoint) -> DualPinchTarget {
        DualPinchTarget.select(split: split, swapped: swapped, onSecondary: containsInset(point))
    }
    private var clearReadout: DispatchWorkItem?
    func zoomLens(_ lens: DualPinchTarget, by scale: CGFloat) {
        guard scale.isFinite, scale > 0, scale != 1, lens != .insetSize else { return }
        work.async {
            guard let pair = self.devices, self.streaming, !self.failed, !self.stopped else { return }
            let device = lens == .rearLens ? pair.rear : pair.front
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let value = LensZoom.factor(device.videoZoomFactor, scale: scale,
                                            minimum: device.minAvailableVideoZoomFactor,
                                            maximum: device.maxAvailableVideoZoomFactor)
                if device.videoZoomFactor != value { device.videoZoomFactor = value }
                let readback = device.videoZoomFactor
                DispatchQueue.main.async {
                    guard self.bridge?.view === self, self.bridge?.ready == true else { return }
                    self.clearReadout?.cancel()
                    self.status.text = Double(readback).formatted(.number.precision(.fractionLength(1))) + "×"
                    let clear = DispatchWorkItem { [weak self] in self?.status.text = nil }
                    self.clearReadout = clear
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: clear)
                }
            } catch { DispatchQueue.main.async { self.onError?(error.localizedDescription) } }
        }
    }
    func moveInset(_ delta: CGPoint) {
        guard !split else { return }
        let frame = (swapped ? rear : front).frame
        let dx = insetBounds.width - frame.width
        let dy = insetBounds.height - frame.height
        if dx > 0 { insetAnchor.x = max(0, min(1, insetAnchor.x + delta.x / dx)) }
        if dy > 0 { insetAnchor.y = max(0, min(1, insetAnchor.y + delta.y / dy)) }
        setNeedsLayout()
    }
    func resizeInset(_ factor: CGFloat) {
        guard !split else { return }
        insetScale = max(0.65, min(1.8, insetScale * factor))
        setNeedsLayout()
    }
    func swapCameras() {
        swapped.toggle(); setNeedsLayout()
    }
    func start() {
        work.async {
            guard !self.configured, !self.stopped else { return }
            self.configured = true
            let pairs = AVCaptureMultiCamSession.isMultiCamSupported ? DualDevices.discover() : []
            guard !pairs.isEmpty else { self.fail("当前镜头组合不支持同时取景"); return }
            var reason = "无法连接前后摄像头"
            for pair in pairs {
                guard self.connect(pair) else { continue }
                // Pressure cost is a prediction, hardware cost is a hard limit.
                if self.session.hardwareCost > 1 || self.session.systemPressureCost > 1 {
                    self.session.beginConfiguration()
                    for case let input as AVCaptureDeviceInput in self.session.inputs {
                        if !DualDevices.configure(input, width: 1280, fps: 24) {
                            _ = DualDevices.configure(input, width: 1280, fps: 30)
                        }
                    }
                    self.session.commitConfiguration()
                }
                guard self.session.hardwareCost <= 1 else { reason = "双摄超出设备负载"; continue }
                self.session.startRunning()
                guard self.session.isRunning else { reason = "双摄启动失败"; continue }
                DispatchQueue.main.async { self.setNeedsLayout() }
                self.devices = pair
                self.monitorFrames(pair)
                return
            }
            self.fail(reason)
        }
    }

    private func connect(_ pair: DualDevices) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for output in session.outputs { session.removeOutput(output) }
        for input in session.inputs { session.removeInput(input) }
        for device in [pair.rear, pair.front] {
            guard let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return false }
            session.addInputWithNoConnections(input)
            guard DualDevices.configure(input, width: 1920, fps: 30) ||
                  DualDevices.configure(input, width: 1280, fps: 24),
                  let port = input.ports.first(where: { $0.mediaType == .video }) else { return false }
            let output = device.position == .back ? rearOutput : frontOutput
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else { return false }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else { return false }
            session.addConnection(connection)
            if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device.position == .front
            }
            output.setSampleBufferDelegate(self, queue: work)
        }
        return true
    }

    private func monitorFrames(_ pair: DualDevices) {
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now() + 5, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped, !self.failed, !self.suspended else { return }
            let critical = [pair.rear, pair.front].contains {
                let level = $0.systemPressureState.level
                return level == .critical || level == .shutdown
            }
            if critical || ProcessInfo.processInfo.thermalState == .critical {
                self.fail("温度或系统负载过高，已退出双摄")
            } else if !self.streaming || CACurrentMediaTime() - min(self.rearTime, self.frontTime) > 3 {
                self.fail(self.rearTime < self.frontTime ? "后置摄像头画面中断" :
                          self.frontTime < self.rearTime ? "前置摄像头画面中断" : "双摄画面中断")
            }
        }
        watchdog = timer
        timer.resume()
    }
    // Keep the chosen pair, framing and lens zoom across a media sheet.
    // Stop capture and its timeout together so browsing cannot trigger a failure.
    func setBrowsing(_ visible: Bool) {
        if visible {
            bridge?.ready = false
            clearReadout?.cancel()
            status.text = NSLocalizedString("正在连接双摄…", comment: "")
        }
        work.async {
            guard let pair = self.devices, !self.failed, !self.stopped, self.suspended != visible else { return }
            self.suspended = visible
            if visible {
                self.watchdog?.cancel()
                self.watchdog = nil
                self.session.stopRunning()
                self.rearFrame = nil; self.frontFrame = nil
                self.streaming = false
                DispatchQueue.main.async { if self.bridge?.view === self { self.bridge?.ready = false } }
            } else {
                self.session.startRunning()
                guard self.session.isRunning else { self.fail("双摄启动失败"); return }
                self.monitorFrames(pair)
            }
        }
    }
    private func connectAudio() {
        guard !audioConnected, let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return }
        session.addInputWithNoConnections(input)
        guard session.canAddOutput(audioOutput), let port = input.ports.first(where: { $0.mediaType == .audio }) else { session.removeInput(input); return }
        session.addOutputWithNoConnections(audioOutput)
        let connection = AVCaptureConnection(inputPorts: [port], output: audioOutput)
        guard session.canAddConnection(connection) else { session.removeOutput(audioOutput); session.removeInput(input); return }
        session.addConnection(connection)
        audioOutput.setSampleBufferDelegate(self, queue: work)
        audioConnected = true
    }
    private func fail(_ reason: String) {
        guard !failed, !stopped else { return }
        failed = true
        DispatchQueue.main.async {
            guard self.bridge?.view === self else { return }
            self.onError?(NSLocalizedString(reason, comment: ""))
            self.onFailure?()
        }
    }
    func stop(completion: (() -> Void)? = nil) {
        if bridge?.view === self { bridge?.ready = false }
        work.async {
            if self.stopped {
                DispatchQueue.main.async { completion?() }
                return
            }
            self.stopped = true
            self.devices = nil
            self.watchdog?.cancel()
            self.watchdog = nil
            if self.writer != nil { self.finishMovie() }
            if self.session.isRunning { self.session.stopRunning() }
            self.session.beginConfiguration()
            for output in self.session.outputs { self.session.removeOutput(output) }
            for input in self.session.inputs { self.session.removeInput(input) }
            self.session.commitConfiguration()
            self.frontFrame = nil; self.rearFrame = nil
            DispatchQueue.main.async { completion?() }
        }
    }
}
struct DualPreview: UIViewRepresentable {
    let bridge: DualCaptureBridge
    let grade: Recipe
    let split: Bool
    let onPhoto: (Data) -> Void
    let onMovie: (URL) -> Void
    let onError: (String) -> Void
    let onFailure: () -> Void
    func makeUIView(context: Context) -> DualPreviewView { let v = DualPreviewView(); v.bridge = bridge; bridge.view = v; v.onPhoto = onPhoto; v.onMovie = onMovie; v.onError = onError; v.onFailure = onFailure; v.start(); return v }
    func updateUIView(_ uiView: DualPreviewView, context: Context) {
        uiView.onPhoto = onPhoto
        uiView.onFailure = onFailure
        uiView.apply(grade, split: split)
    }
    static func dismantleUIView(_ uiView: DualPreviewView, coordinator: ()) { uiView.stop() }
}
