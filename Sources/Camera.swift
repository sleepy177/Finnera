import AVFoundation
import CoreImage
import CoreLocation
import Photos
import SwiftUI
import UIKit
import ImageIO

final class CaptureLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    override init() { super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyHundredMeters }
    func enable(_ enabled: Bool) {
        if !enabled { manager.stopUpdatingLocation(); return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways { manager.startUpdatingLocation() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if UserDefaults.standard.bool(forKey:"finnera.location.enabled") { enable(true) }
    }
    var current: CLLocation? {
        guard UserDefaults.standard.bool(forKey:"finnera.location.enabled"), let l = manager.location, abs(l.timestamp.timeIntervalSinceNow) < 60, l.horizontalAccuracy >= 0 else { return nil }
        return l
    }
}
final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate {
    weak var previewView: PreviewView?
    let session = AVCaptureSession()
    let captureLocation = CaptureLocation()
    @Published private(set) var shotDate = Date()
    @Published private(set) var shotLocation: CLLocation?
    var shotProperties: [String:Any] { guard let data = original ?? photo, let source = CGImageSourceCreateWithData(data as CFData,nil) else { return [:] }; return CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] ?? [:] }
    func removeShotLocation() {
        guard unsaved, !busy else { return }
        shotLocation = nil
        guard let draft else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { self.draft = try await MediaStore.shared.update(draft, removeLocation: true) }
            catch {
                if let lat = draft.latitude, let lon = draft.longitude { shotLocation = CLLocation(latitude: lat, longitude: lon) }
                message = error.localizedDescription
            }
        }
    }
    var shotModel: String { (shotProperties[kCGImagePropertyTIFFDictionary as String] as? [String:Any])?[kCGImagePropertyTIFFModel as String] as? String ?? UIDevice.current.model }
    private let queue = DispatchQueue(label: "finnera.capture")
    private let output = AVCapturePhotoOutput()
    @Published var liveEnabled = false
    @Published private(set) var liveAvailable = false
    @Published var stack = CaptureStack.single
    @Published private(set) var canBracket = false
    private var currentRequest: StillRequest?
    private var pairedDraft = false
    private(set) var draftMotion: URL?
    private(set) var rawData: Data?
    @Published private(set) var formats: [StillEncoding] = []
    @Published private(set) var lenses: [CaptureLens] = []
    @Published private(set) var maxPhotoMP: Int?
    @Published var largestPhoto = false
    @Published var encoding: StillEncoding = .jpeg
    private func refreshLiveSupport() {
        guard let device = input?.device, session.outputs.contains(output) else { return }
        let photographic = session.sessionPreset == .photo
        if photographic && output.isAppleProRAWSupported && !output.isAppleProRAWEnabled { output.isAppleProRAWEnabled = true }
        let sizes = StillPlan.sizes(device)
        if photographic, let size = sizes.last,
           size.width != output.maxPhotoDimensions.width || size.height != output.maxPhotoDimensions.height {
            output.maxPhotoDimensions = size
        }
        let formats = photographic ? StillPlan.formats(output) : []
        let modes = CaptureLens.devices(device.position).map(CaptureLens.init)
        let supported = photographic && output.isLivePhotoCaptureSupported
        if supported && !output.isLivePhotoCaptureEnabled { output.isLivePhotoCaptureEnabled = true }
        let available = supported && output.isLivePhotoCaptureEnabled
        let brackets = photographic && output.maxBracketedCapturePhotoCount >= 3 && output.availablePhotoCodecTypes.contains(.jpeg)
        let maximum = sizes.last.map { Int((Double($0.width) * Double($0.height) / 1_000_000).rounded()) }
        DispatchQueue.main.async {
            self.liveAvailable = available
            self.lenses = modes
            if !available { self.liveEnabled = false }
            guard photographic else { return }
            self.canBracket = brackets
            if !brackets { self.stack = .single }
            self.formats = formats
            self.maxPhotoMP = sizes.count > 1 ? maximum : nil
            if !formats.contains(self.encoding), let fallback = formats.first {
                self.encoding = fallback
                self.message = "当前镜头已切换为 " + fallback.rawValue
            }
        }
    }
    private let movieOutput = AVCaptureMovieFileOutput()
    @Published private(set) var recording = false
    @Published private(set) var movieAvailable = false
    @Published private(set) var videoPresets: [String] = []
    @Published var videoQuality = "1080p"
    @Published private(set) var frameRates: [Int32] = []
    @Published private(set) var frameRate: Int32 = 0
    private func readFrameRates(_ device: AVCaptureDevice) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        let rates = [Int32(24), 25, 30, 50, 60].filter { fps in
            ranges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
        }
        let fixed = device.activeVideoMinFrameDuration == device.activeVideoMaxFrameDuration
        let current = rates.first { CMTime(value: 1, timescale: $0) == device.activeVideoMinFrameDuration }
        DispatchQueue.main.async { self.frameRates = rates; self.frameRate = fixed ? (current ?? 0) : 0 }
    }
    func setFrameRate(_ rate: Int32) {
        guard !busy, !recording, !switching else { return }
        adjustDevice { d in
            if rate == 0 {
                d.activeVideoMinFrameDuration = .invalid
                d.activeVideoMaxFrameDuration = .invalid
            } else {
                let duration = CMTime(value: 1, timescale: rate)
                guard d.activeFormat.videoSupportedFrameRateRanges.contains(where: {
                    $0.minFrameDuration <= duration && duration <= $0.maxFrameDuration
                }) else {
                    DispatchQueue.main.async { self.message = "当前格式不支持该帧率" }
                    return
                }
                d.activeVideoMinFrameDuration = duration
                d.activeVideoMaxFrameDuration = duration
            }
            self.readFrameRates(d)
        }
    }
    private func refreshVideoPresets() {
        let choices: [(String, AVCaptureSession.Preset)] = [("720p", .hd1280x720), ("1080p", .hd1920x1080), ("4K", .hd4K3840x2160)]
        let available = choices.filter { session.canSetSessionPreset($0.1) }.map { $0.0 }
        DispatchQueue.main.async { self.videoPresets = available; if !available.contains(self.videoQuality) { self.videoQuality = available.last ?? "1080p" } }
    }
    func setVideoMode(_ enabled: Bool, quality: String, completion: ((Bool) -> Void)? = nil) {
        guard !recording, !busy, !switching else { completion?(false); return }
        switching = true
        queue.async {
            var didSetMode = false
            defer {
                let success = didSetMode
                DispatchQueue.main.async { self.switching = false; completion?(success) }
            }
            guard !self.movieOutput.isRecording, self.input != nil else { return }
            let preset: AVCaptureSession.Preset = !enabled ? .photo : quality == "4K" ? .hd4K3840x2160 : quality == "720p" ? .hd1280x720 : .hd1920x1080
            guard self.session.canSetSessionPreset(preset) else { DispatchQueue.main.async { self.message = "当前镜头不支持所选分辨率" }; return }
            self.session.beginConfiguration()
            if enabled && self.output.isLivePhotoCaptureEnabled { self.output.isLivePhotoCaptureEnabled = false }
            self.session.sessionPreset = preset
            if #available(iOS 16, *), self.session.outputs.contains(self.videoOutput) {
                self.videoOutput.automaticallyConfiguresOutputBufferDimensions = !enabled
                if enabled { self.videoOutput.deliversPreviewSizedOutputBuffers = false }
            }
            self.session.commitConfiguration()
            didSetMode = self.session.sessionPreset == preset
            self.refreshLiveSupport()
            if enabled { DispatchQueue.main.async { self.videoQuality = quality } }
            if let c = self.videoOutput.connection(with: .video) ?? self.movieOutput.connection(with: .video), c.isVideoStabilizationSupported {
                c.preferredVideoStabilizationMode = enabled ? .auto : .off
            }
            if let d = self.input?.device { self.configurePro(d); self.configureZoom(d, reset: false) }
        }
    }
    @Published private(set) var pendingMovie: URL?
    private var audioInput: AVCaptureDeviceInput?
    private let micOutput = AVCaptureAudioDataOutput()
    private var recorder: MovieRecorder?
    @Published var hevc = false
    @Published private(set) var dataVideo = false
    @Published private(set) var paused = false
    @Published private(set) var movieSeconds = 0
    func pauseMovie() {
        guard recording, !busy else { return }
        paused.toggle()
        let value = paused
        previewQueue.async { self.recorder?.paused = value }
    }
    private func finishStream(_ reason: String? = nil) {
        guard let recorder else { return }
        self.recorder = nil
        DispatchQueue.main.async { self.busy = true }
        recorder.finish { error in
            DispatchQueue.main.async {
                self.recording = false
                self.busy = false
                self.paused = false
                if FileManager.default.fileExists(atPath: recorder.url.path) { self.pendingMovie = recorder.url }
                self.message = reason ?? error?.localizedDescription ?? "录像完成，请保存"
            }
        }
    }
    private func stopStream() {
        queue.async { if self.movieOutput.isRecording { self.movieOutput.stopRecording() } }
        previewQueue.async { self.finishStream("录像中断，请检查已录制片段") }
    }
    func toggleRecording() {
        guard ready, !busy, !switching, movieAvailable else { message = "相机正在准备或当前模式不支持录像"; return }
        if recording {
            busy = true
            if dataVideo { previewQueue.async { self.finishStream() } }
            else { queue.async { if self.movieOutput.isRecording { self.movieOutput.stopRecording() } } }
            return
        }
        guard ProcessInfo.processInfo.thermalState != .critical else { message = "设备过热，冷却后再录像"; return }
        let useHEVC = hevc, useStream = dataVideo
        guard pendingMovie == nil else { message = "请先保存上一段录像"; return }
        busy = true
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            self.queue.async {
                guard self.wantsRunning, self.session.isRunning else { DispatchQueue.main.async { self.busy = false }; return }
                if allowed && self.audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: microphone) {
                    self.session.beginConfiguration()
                    if self.session.canAddInput(input) { self.session.addInput(input); self.audioInput = input }
                    self.session.commitConfiguration()
                }
                let url: URL
                do {
                    url = try MediaStore.newMovie(dual: false)
                    try CaptureCapacity.check(url)
                } catch { DispatchQueue.main.async { self.busy = false; self.message = error.localizedDescription }; return }
                guard !FileManager.default.fileExists(atPath: url.path) else { DispatchQueue.main.async { self.pendingMovie = url; self.busy = false; self.message = "请先处理上一段录像" }; return }
                if useStream {
                    guard self.videoOutput.connection(with: .video)?.isActive == true else {
                        DispatchQueue.main.async { self.busy = false; self.message = "视频数据连接不可用" }
                        return
                    }
                    if allowed && self.audioInput != nil && !self.session.outputs.contains(self.micOutput) {
                        self.session.beginConfiguration()
                        if self.session.canAddOutput(self.micOutput) {
                            self.session.addOutput(self.micOutput)
                            self.micOutput.setSampleBufferDelegate(self, queue: self.previewQueue)
                        }
                        self.session.commitConfiguration()
                    }
                    let sound = allowed && self.micOutput.connection(with: .audio)?.isActive == true
                    self.previewQueue.async {
                        do {
                            self.recorder = try MovieRecorder(url: url, hevc: useHEVC, sound: sound)
                            DispatchQueue.main.async {
                                self.movieSeconds = 0; self.recording = true; self.busy = false
                                self.message = sound ? "" : "麦克风不可用，正在静音录像"
                            }
                        } catch { DispatchQueue.main.async { self.busy = false; self.message = error.localizedDescription } }
                    }
                    return
                }
                guard let connection = self.movieOutput.connection(with: .video), connection.isActive else { DispatchQueue.main.async { self.busy = false; self.message = "录像连接不可用" }; return }
                if connection.isVideoRotationAngleSupported(self.captureAngle) { connection.videoRotationAngle = self.captureAngle }
                else if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                self.movieOutput.startRecording(to: url, recordingDelegate: self)
            }
        }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.recording = true; self.busy = false }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let successful = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
        DispatchQueue.main.async {
            self.recording = false; self.busy = false
            if FileManager.default.fileExists(atPath: outputFileURL.path) { self.pendingMovie = outputFileURL }
            self.message = successful ? "录像完成，请保存" : error?.localizedDescription ?? "录像失败"
        }
    }
    func acceptDualPhoto(_ data: Data) {
        guard !unsaved else { message = "请先处理上一张照片"; return }
        shotDate = Date(); shotLocation = captureLocation.current
        receive(data, original: data, recipe: Recipe(), origin: .dual)
    }
    func acceptDualMovie(_ url: URL) {
        guard pendingMovie == nil else { message = "请先保存上一段录像"; return }
        pendingMovie = url
        message = "双摄录像完成"
    }
    private func nextMovie() async -> URL? { try? await MediaStore.shared.pendingMovies().first }
    func discardMovie() {
        guard !busy, !recording, let url = pendingMovie else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await Task.detached { try FileManager.default.removeItem(at: url) }.value
                pendingMovie = await nextMovie()
                message = ""
            } catch { message = error.localizedDescription }
        }
    }
    func saveMovie(localOnly: Bool = false) {
        guard let url = pendingMovie, !busy, !recording else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
                let archived = try await MediaStore.shared.importMovie(url, date: date,
                    origin: url.lastPathComponent.hasPrefix("Recording-Dual-") ? .dual : .camera, systemID: nil)
                // The only delete is after the complete movie is durably archived.
                try await Task.detached { try FileManager.default.removeItem(at: url) }.value
                pendingMovie = await nextMovie()
                message = "录像已保留在 App 内"
                guard !localOnly else { return }
                do {
                    let id = try await MediaExport.movie(MediaStore.shared.file(archived, archived.current))
                    _ = try await MediaStore.shared.update(archived, systemID: id)
                    message = "录像已保存"
                } catch { message = "录像已保留在 App 内 · " + error.localizedDescription }
            } catch { message = error.localizedDescription }
        }
    }
    private let videoOutput = AVCaptureVideoDataOutput()
    private let previewQueue = DispatchQueue(label: "finnera.live-filter", qos: .userInitiated)
    private let previewContext = Look.makeContext()
    @Published var portrait = PortraitSettings()
    private let portraitRenderer = PortraitRenderer()
    @Published var monitoring = Monitoring()
    private var aids = Monitoring()
    @Published private(set) var subjectFrame: CGImage?
    private var subjectActive = false
    private var subjectGeneration = 0
    private var streamGeneration = 0
    func setSubjectPreview(_ enabled: Bool) {
        subjectGeneration += 1
        let generation = subjectGeneration
        subjectFrame = nil
        previewQueue.async { self.subjectActive = enabled; self.streamGeneration = generation }
    }
    @Published private(set) var lookSample: LookSample?
    private var sampleRequested = false
    func samplePalette() {
        lookSample = nil
        previewQueue.async { self.sampleRequested = true }
    }
    private var previewPortrait = PortraitSettings()
    private var revision = 0
    private var activeRevision = 0
    private var previewLook: Look = .natural
    private var previewStrength = 1.0, previewTone = 0.0, previewChroma = 0.0
    private var lastPreviewTime = 0.0
    private let previewDelivery = DispatchSemaphore(value: 1)
    @Published private(set) var filteredFrame: CGImage?
    @Published private(set) var histogram: [CGFloat] = []
    private var histogramEnabled = false
    private var lastHistogramTime = 0.0
    func setHistogramEnabled(_ enabled: Bool) { previewQueue.async { self.histogramEnabled = enabled } }
    private func calculateHistogram(_ image: CIImage) -> [CGFloat]? {
        let e = image.extent
        guard !e.isEmpty, !e.isInfinite, e.width.isFinite, e.height.isFinite else { return nil }
        let small = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: 64 / e.width, y: 64 / e.height))
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress { previewContext.render(small, toBitmap: base, rowBytes: 64 * 4, bounds: CGRect(x: 0, y: 0, width: 64, height: 64), format: .RGBA8, colorSpace: Look.sRGB) }
        }
        var bins = [CGFloat](repeating: 0, count: 32)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let luma = 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i+1]) + 0.0722 * Double(pixels[i+2])
            bins[min(31, Int(luma) / 8)] += 1
        }
        let peak = max(1, bins.max() ?? 1)
        return bins.map { $0 / peak }
    }
    func updateLiveLook(_ look: Look, strength: Double, tone: Double, chroma: Double) {
        let settings = liveEnabled ? PortraitSettings() : portrait
        let assists = monitoring
        revision += 1
        let next = revision
        if !assists.enabled && !settings.enabled && (!strength.isFinite || strength <= 0 || (look == .natural && tone == 0 && chroma == 0)) { filteredFrame = nil }
        previewQueue.async { self.activeRevision = next; self.aids = assists; self.previewPortrait = settings; self.previewLook = look; self.previewStrength = strength; self.previewTone = tone; self.previewChroma = chroma }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === micOutput {
            do { try recorder?.appendAudio(sampleBuffer) } catch { finishStream(error.localizedDescription) }
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let raw = CIImage(cvPixelBuffer: buffer)
        if sampleRequested {
            sampleRequested = false
            let scale = min(1, 220 / max(raw.extent.width, raw.extent.height))
            let tile = raw.transformed(by: .init(scaleX: scale, y: scale))
            if let sample = previewContext.createCGImage(tile, from: tile.extent) {
                DispatchQueue.main.async { self.lookSample = LookSample(image: sample) }
            }
        }
        var recorded: CIImage?
        if let recorder, !recorder.paused {
            let image = previewLook.process(portraitRenderer.render(raw, settings: previewPortrait, live: true), strength: previewStrength, tone: previewTone, chroma: previewChroma)
            do {
                let previous = Int(recorder.elapsed)
                recorded = try recorder.append(image, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), context: previewContext)
                let seconds = Int(recorder.elapsed)
                if seconds != previous { DispatchQueue.main.async { self.movieSeconds = seconds } }
            } catch { finishStream(error.localizedDescription) }
        }
        let now = CACurrentMediaTime()
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        guard now - lastPreviewTime >= 1.0 / (hot ? 12 : 30.5) else { return }
        lastPreviewTime = now
        let needsFilter = aids.enabled || previewPortrait.enabled || previewStrength > 0 && (previewLook != .natural || previewTone != 0 || previewChroma != 0)
        guard needsFilter || histogramEnabled || subjectActive else { return }
        guard previewDelivery.wait(timeout: .now()) == .success else { return }
        let scale = min(1, (hot ? 640 : 1080) / max(raw.extent.width, raw.extent.height))
        let small = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let image = recorded?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) ?? previewLook.process(portraitRenderer.render(small, settings: previewPortrait, live: true), strength: previewStrength, tone: previewTone, chroma: previewChroma, preview: true)
        let subject = subjectActive ? previewContext.createCGImage(image, from: image.extent) : nil
        var mainFrame: CGImage?
        if needsFilter {
            if !aids.enabled, let subject { mainFrame = subject }
            else { mainFrame = previewContext.createCGImage(aids.overlay(image), from: image.extent) }
        }
        let frame = mainFrame
        var bins: [CGFloat]?
        if histogramEnabled && now - lastHistogramTime >= 0.2 { lastHistogramTime = now; bins = calculateHistogram(image) }
        let values = bins
        let token = activeRevision, generation = streamGeneration
        DispatchQueue.main.async {
            defer { self.previewDelivery.signal() }
            if self.revision == token, let frame { self.filteredFrame = frame }
            if self.revision == token, self.subjectGeneration == generation, let subject { self.subjectFrame = subject }
            if self.revision == token, let values { self.histogram = values }
        }
    }
    private var facing: [String: Bool] = [:]
    private var mirrorCapture: Bool {
        guard let device = input?.device else { return false }
        return facing[device.uniqueID] ?? (device.position == .front)
    }
#if FINNERA_DUO_SDK
    func updateDirections(_ directions: [String: Bool]) {
        queue.async {
            self.facing = directions
            if let c = self.videoOutput.connection(with: .video), c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = self.mirrorCapture
            }
        }
    }
#endif
    private func configurePreviewConnection() {
        guard let c = videoOutput.connection(with: .video) else { return }
        if c.isVideoRotationAngleSupported(previewAngle) { c.videoRotationAngle = previewAngle }
        if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirrorCapture }
    }
    private var input: AVCaptureDeviceInput?
    private(set) var recipe = Recipe()
    private var fused: Data?
    var editSource: Data? { fused ?? original }
    var canEdit: Bool { original != nil && !pairedDraft && !busy && !recording }
    private(set) var draft: Moment?
    private var sourceID: UUID?
    var resourceID: UUID? { draft?.id ?? sourceID }
    private var origin: Moment.Origin = .camera
    private var exportedID: String?
    private var systemWriteSucceeded = false

    @MainActor func develop(_ settings: Recipe) async throws {
        guard canEdit, let original, let source = editSource else { throw DevelopFailure.unavailable }
        busy = true
        defer { busy = false }
        guard let output = await Task.detached(priority: .userInitiated, operation: { settings.render(source) }).value else {
            throw DevelopFailure.rendering
        }
        let encoded = try PropertyListEncoder().encode(settings)
        if let old = draft {
            draft = try await MediaStore.shared.edit(old, image: output, recipe: encoded)
        } else {
            var packet = try makePacket(output, original: original)
            packet.recipe = encoded
            draft = try await MediaStore.shared.create(packet)
        }
        recipe = settings
        photo = output
        unsaved = true
        systemWriteSucceeded = false
        exportedID = nil
        message = "已更新照片草稿"
    }
    override init() {
        super.init()
        busy = true
        Task { @MainActor in
            defer { busy = false }
            pendingMovie = await nextMovie()
            do { try await MediaStore.shared.migrateDraft() }
            catch { message = "旧草稿仍保留在设备中 · " + error.localizedDescription }
            do {
                let index = try await MediaStore.shared.index()
                if index.unreadable > 0 { message = "部分本地影像需恢复，原文件已保留" }
                guard let item = index.items.first(where: { $0.pending && $0.kind != .video }) else { return }
                let data = try await MediaStore.shared.packet(item)
                draft = item
                shotDate = data.date
                if let lat = data.latitude, let lon = data.longitude {
                    shotLocation = CLLocation(latitude: lat, longitude: lon)
                }
                fused = data.fusion; rawData = data.raw; origin = data.origin
                recipe = (try? PropertyListDecoder().decode(Recipe.self, from: data.recipe)) ?? Recipe()
                draftMotion = data.motion
                pairedDraft = draftMotion != nil
                original = data.original; photo = data.image; unsaved = true
                message = "已恢复上次未保存的照片"
            } catch { message = error.localizedDescription }
        }
    }
    private func makePacket(_ image: Data, original: Data) throws -> PhotoPacket {
        try PhotoPacket(image: image, original: original, recipe: PropertyListEncoder().encode(recipe),
                        date: shotDate, origin: origin, latitude: shotLocation?.coordinate.latitude,
                        longitude: shotLocation?.coordinate.longitude, fusion: fused, raw: rawData,
                        motion: draftMotion, parent: sourceID)
    }
    private func receive(_ image: Data, original: Data, recipe: Recipe, origin: Moment.Origin = .camera,
                         fusion: Data? = nil, raw: Data? = nil, motion: URL? = nil, series: Int = 0, archived: Moment? = nil) {
        self.recipe = recipe; self.origin = origin
        sourceID = nil; draft = nil; exportedID = nil; systemWriteSucceeded = false
        fused = fusion; rawData = raw; draftMotion = motion; pairedDraft = motion != nil
        self.original = original; photo = image; unsaved = true; busy = true
        if series <= 1 { showDevelopment(image, ratio: recipe.ratio) }
        if let archived {
            draft = archived
            busy = false
            if series > 0 { save(continueSeries: series - 1) }
            return
        }
        Task { @MainActor in
            do {
                let packet = try makePacket(image, original: original)
                let saved = try await MediaStore.shared.create(packet)
                draft = saved
                if let motion, let resource = saved.motion {
                    draftMotion = MediaStore.shared.file(saved, resource)
                    try? FileManager.default.removeItem(at: motion)
                }
                busy = false
                if series > 0 { save(continueSeries: series - 1) }
            } catch {
                busy = false
                message = "草稿写入失败，请立即保存照片 · " + error.localizedDescription
            }
        }
    }
    @Published var unsaved = false
    @Published var front = false
    @Published var activeDevice: AVCaptureDevice?
    private var captureAngle: CGFloat = 90
    func updateCaptureAngle(_ angle: CGFloat) { queue.async { self.captureAngle = angle } }
    private var previewAngle: CGFloat = 90
    func updatePreviewAngle(_ angle: CGFloat) {
        queue.async {
            self.previewAngle = angle
            if let connection = self.videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
    @Published var switching = false
    @Published var original: Data?
    @Published var flash = false
    @Published private(set) var torch = false
    func setTorch(_ enabled: Bool) {
        adjustDevice { device in
            guard device.hasTorch else { return }
            let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
            guard device.isTorchModeSupported(mode), !enabled || device.isTorchAvailable else {
                DispatchQueue.main.async { self.message = "当前镜头暂时无法补光" }
                return
            }
            device.torchMode = mode
            DispatchQueue.main.async { self.torch = enabled }
        }
    }
    @Published var flashAvailable = false
    @Published var zoom: CGFloat = 1
    @Published var minZoom: CGFloat = 1
    @Published var maxZoom: CGFloat = 1
    @Published var stops: [CGFloat] = [1]
    @Published private(set) var zoomScaleModel = ZoomScale(minimum: 1, maximum: 1, multiplier: 1, switches: [])
    @Published private(set) var baseFocal: CGFloat = 0
    private var zoomScale: CGFloat = 1
    private var zoomObservation: NSKeyValueObservation?
    private var lastZoomTick: CGFloat = 1
    private func configureZoom(_ device: AVCaptureDevice, reset: Bool = true) {
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let multiplier: CGFloat
        if #available(iOS 18, *), device.displayVideoZoomFactorMultiplier > 0 {
            multiplier = device.displayVideoZoomFactorMultiplier
        } else if device.constituentDevices.first?.deviceType == .builtInUltraWideCamera {
            multiplier = 1 / max(1, switches.first ?? 1)
        } else { multiplier = 1 }
        let model = ZoomScale(minimum: device.minAvailableVideoZoomFactor, maximum: device.maxAvailableVideoZoomFactor,
                              multiplier: multiplier, switches: switches, native: device.activeFormat.secondaryNativeResolutionZoomFactors)
        let scale = 1 / multiplier
        let fov = CGFloat(device.activeFormat.videoFieldOfView) * .pi / 180
        let focal = fov > 0 && fov < .pi ? 18 * scale / tan(fov / 2) : 0
        zoomScale = scale
        zoomObservation?.invalidate()
        if reset, (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = min(max(scale, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.unlockForConfiguration()
        }
        DispatchQueue.main.async { self.baseFocal = focal; self.zoomScaleModel = model; self.minZoom = model.lower; self.maxZoom = model.upper; self.stops = model.stops; self.flashAvailable = device.hasFlash }
        zoomObservation = device.observe(\.videoZoomFactor, options: [.initial, .new]) { [weak self] d, _ in
            let value = d.videoZoomFactor / scale
            DispatchQueue.main.async { self?.zoom = value }
        }
    }
    func setZoom(_ value: CGFloat, animated: Bool) {
        guard ready, !switching, value.isFinite, value > 0 else { return }
        let target = min(max(value, minZoom), maxZoom)
        if let mark = stops.first(where: { abs(log(target / $0)) < 0.025 }), abs(log(lastZoomTick / mark)) > 0.025 {
            Feedback.selection()
            lastZoomTick = mark
        } else if abs(log(target / lastZoomTick)) > 0.08 { lastZoomTick = target }
        queue.async {
            guard let d = self.input?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                if d.isRampingVideoZoom { d.cancelVideoZoomRamp() }
                let factor = LensZoom.factor(target, scale: self.zoomScale, minimum: d.minAvailableVideoZoomFactor, maximum: d.maxAvailableVideoZoomFactor)
                if animated {
                    let distance = abs(log(max(0.01, factor) / max(0.01, d.videoZoomFactor)))
                    let rate = Float(min(8, max(1.5, distance * 5)))
                    d.ramp(toVideoZoomFactor: factor, withRate: rate)
                } else {
                    d.videoZoomFactor = factor
                }
                if !animated {
                    let actual = d.videoZoomFactor / self.zoomScale
                    DispatchQueue.main.async { self.zoom = actual }
                }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
    @Published var whiteBalanceSupported = false
    @Published var manualWhiteBalance = false
    @Published var temperature: Float = 6500
    @Published var tint: Float = 0
    func applyWhiteBalance() {
        let manual = manualWhiteBalance, t = min(10000, max(2500, temperature)), tint = min(100, max(-100, tint))
        adjustDevice { d in
            if manual && d.isWhiteBalanceModeSupported(.locked) {
                let raw = d.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: t, tint: tint))
                let limit = d.maxWhiteBalanceGain
                let gains = AVCaptureDevice.WhiteBalanceGains(redGain: min(limit, max(1, raw.redGain)), greenGain: min(limit, max(1, raw.greenGain)), blueGain: min(limit, max(1, raw.blueGain)))
                d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
    }
    @Published var exposureBias: Float = 0
    @Published var minBias: Float = 0
    @Published var maxBias: Float = 0
    @Published var iso: Float = 100
    @Published var minISO: Float = 100
    @Published var maxISO: Float = 100
    @Published var shutter: Double = 1.0 / 60
    @Published var minShutter: Double = 1.0 / 1000
    @Published var maxShutter: Double = 1.0 / 30
    @Published var manualSupported = false
    @Published var focusSupported = false
    @Published var focus: Float = 0.5
    @Published var manualExposure = false
    @Published private(set) var manualFocus = false
    private var meterGeneration = 0
    // This readback runs only while a manual panel is visible. No polling on the viewfinder.
    func readMeter() {
        guard ready, !switching, !busy else { return }
        let generation = meterGeneration
        queue.async {
            guard let device = self.input?.device else { return }
            let iso = device.iso, time = device.exposureDuration.seconds, position = device.lensPosition
            let ev = device.exposureTargetBias
            let gains = device.deviceWhiteBalanceGains
            let bound = device.maxWhiteBalanceGain
            let read = AVCaptureDevice.WhiteBalanceGains(
                redGain: max(1, min(gains.redGain, bound)),
                greenGain: max(1, min(gains.greenGain, bound)),
                blueGain: max(1, min(gains.blueGain, bound)))
            let white = device.temperatureAndTintValues(for: read)
            let manual = device.exposureMode == .custom
            let focusLocked = device.focusMode == .locked
            let wbLocked = device.whiteBalanceMode == .locked
            DispatchQueue.main.async {
                guard generation == self.meterGeneration, self.activeDevice === device else { return }
                if iso.isFinite && iso > 0 { self.iso = iso }
                if time.isFinite && time > 0 { self.shutter = time }
                if position.isFinite { self.focus = position }
                if ev.isFinite { self.exposureBias = ev }
                if white.temperature.isFinite { self.temperature = min(10000, max(2500, white.temperature)) }
                if white.tint.isFinite { self.tint = min(100, max(-100, white.tint)) }
                self.manualExposure = manual
                self.manualWhiteBalance = wbLocked
                self.manualFocus = focusLocked
            }
        }
    }
    private func configurePro(_ d: AVCaptureDevice) {
        readFrameRates(d)
        DispatchQueue.main.async {
            self.minBias = d.minExposureTargetBias; self.maxBias = d.maxExposureTargetBias
            self.minISO = d.activeFormat.minISO; self.maxISO = d.activeFormat.maxISO
            self.iso = d.iso
            self.minShutter = CMTimeGetSeconds(d.activeFormat.minExposureDuration)
            self.maxShutter = CMTimeGetSeconds(d.activeFormat.maxExposureDuration)
            self.shutter = CMTimeGetSeconds(d.exposureDuration)
            self.manualSupported = d.isExposureModeSupported(.custom)
            self.focusSupported = d.isLockingFocusWithCustomLensPositionSupported
            self.whiteBalanceSupported = d.isWhiteBalanceModeSupported(.locked)
            self.manualWhiteBalance = d.whiteBalanceMode == .locked
            self.manualExposure = d.exposureMode == .custom
            self.exposureBias = d.exposureTargetBias
            self.focus = d.lensPosition; self.manualFocus = d.focusMode == .locked
        }
    }
    func adjustDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        meterGeneration &+= 1
        queue.async {
            guard let d = self.input?.device else { return }
            do { try d.lockForConfiguration(); defer { d.unlockForConfiguration() }; change(d) }
            catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
    func applyBias(_ value: Float) {
        guard value.isFinite else { return }
        exposureBias = min(maxBias, max(minBias, value))
        adjustDevice { d in d.setExposureTargetBias(min(max(value, d.minExposureTargetBias), d.maxExposureTargetBias), completionHandler: nil) }
    }
    func applyExposure() {
        lockRequest = nil; locked = false
        let manual = manualExposure, i = iso, t = shutter
        adjustDevice { d in
            if manual && d.isExposureModeSupported(.custom) {
                let requested = CMTime(seconds: t, preferredTimescale: 1000000000)
                let duration = CMTimeMaximum(d.activeFormat.minExposureDuration, CMTimeMinimum(d.activeFormat.maxExposureDuration, requested))
                d.setExposureModeCustom(duration: duration, iso: min(max(i, d.activeFormat.minISO), d.activeFormat.maxISO), completionHandler: nil)
            } else if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        }
    }
    func applyFocus(_ value: Float) {
        guard value.isFinite else { return }
        let value = min(1, max(0, value))
        focus = value
        manualFocus = true
        lockRequest = nil; locked = false
        adjustDevice { d in
            if d.isLockingFocusWithCustomLensPositionSupported { d.setFocusModeLocked(lensPosition: value, completionHandler: nil) }
        }
    }
    func autoFocus() {
        lockRequest = nil; locked = false
        manualFocus = false
        adjustDevice { d in
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        }
    }
    @Published var ready = false
    private var wantsRunning = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    private func observeSession() {
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            let heat = ProcessInfo.processInfo.thermalState
            if heat == .serious || heat == .critical {
                self?.setTorch(false)
                self?.message = "设备温度较高，已降低预览负载"
                if heat == .critical { self?.stopStream() }
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancelDevelopment()
            self?.filteredFrame = nil
            self?.previewQueue.async { [weak self] in self?.previewContext.clearCaches(); Look.context.clearCaches() }
        })
        lifecycleObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.recording, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            self.stopStream()
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] _ in
            self?.stopStream()
            DispatchQueue.main.async { self?.ready = false; self?.message = "相机会话暂时中断" }
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self = self, self.wantsRunning else { return }
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async { self.ready = running; if running && self.message == "相机会话暂时中断" { self.message = "" } }
            }
        })
        lifecycleObservers.append(center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
            self?.stopStream()
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self?.queue.async { [weak self] in
                guard let self = self else { return }
                if error?.code == .mediaServicesWereReset && self.wantsRunning && !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async { self.ready = running; if !running { self.message = error?.localizedDescription ?? "相机运行异常" } }
            }
        })
    }
    deinit { lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) } }
    @Published var busy = false
    @Published var message = ""
    private let shutterSounds = ShutterSound()
    @Published var development: PrintFrame?
    @Published private(set) var shutterPulse = 0
    private var printGeneration = 0
    @Published private(set) var thumbnail: CGImage?
    @Published var photo: Data? {
        didSet { updateThumbnail() }
    }
    func cancelDevelopment() {
        printGeneration += 1
        development = nil
    }
    private var thumbnailToken = UUID()
    private func updateThumbnail() {
        cancelDevelopment()
        guard let photo else { thumbnailToken = UUID(); thumbnail = nil; return }
        let token = UUID()
        thumbnailToken = token
        DispatchQueue.global(qos: .utility).async {
            let thumb = PrintFrame.thumbnail(photo, limit: 160)
            DispatchQueue.main.async { if self.thumbnailToken == token { self.thumbnail = thumb } }
        }
    }
    private func showDevelopment(_ data: Data, ratio: CGFloat?) {
        guard UserDefaults.standard.object(forKey: "finnera.development") as? Bool ?? true else { return }
        let generation = printGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = PrintFrame.thumbnail(data, limit: 1440) else { return }
            DispatchQueue.main.async {
                guard self.printGeneration == generation else { return }
                self.development = PrintFrame(image: image, ratio: ratio)
            }
        }
    }
    func shutterFeedback(_ cue: ShutterSound.Cue?) {
        shutterPulse += 1
        shutterSounds.play(cue)
        Feedback.shutter()
    }
    private var authorizing = false
    func start() {
        captureLocation.enable(UserDefaults.standard.bool(forKey: "finnera.location.enabled"))
        queue.async {
            self.wantsRunning = true
            self.observeSession()
            guard !self.authorizing else { return }
            if self.session.isRunning {
                DispatchQueue.main.async { self.ready = true }
                return
            }
            self.authorizing = true
            self.requestCamera()
        }
    }
    private func requestCamera() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            self.queue.async {
                self.authorizing = false
                guard self.wantsRunning else { return }
                guard allowed else { DispatchQueue.main.async { self.message = "请在设置中允许相机权限" }; return }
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
                    self.output.maxPhotoQualityPrioritization = .quality
                    self.videoOutput.alwaysDiscardsLateVideoFrames = true
                    self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput); self.videoOutput.setSampleBufferDelegate(self, queue: self.previewQueue); self.configurePreviewConnection() }
                    if self.session.outputs.contains(self.videoOutput) {
                        DispatchQueue.main.async { self.dataVideo = true; self.movieAvailable = true }
                    } else if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput); DispatchQueue.main.async { self.movieAvailable = true } }
                    self.refreshVideoPresets()
                    self.configureZoom(device)
                    self.configurePro(device)
                    DispatchQueue.main.async { self.activeDevice = device }
                }
                self.refreshLiveSupport()
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning
                DispatchQueue.main.async {
                    self.ready = running
                    if running && self.message.contains("允许相机") { self.message = "" }
                    if !running { self.message = "无法启动相机，请检查权限或稍后重试" }
                }
            }
        }
    }
    func stop(completion: (() -> Void)? = nil) {
        cancelDevelopment()
        captureLocation.enable(false)
        setTorch(false)
        ready = false
        remaining = 0
        queue.async {
            self.wantsRunning = false
            self.stopStream()
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                self.ready = false
                self.filteredFrame = nil
                completion?()
            }
        }
    }
    private var remaining = 0
    func capture(_ look: Look, strength: Double, tone: Double, chroma: Double, ratio: CGFloat?, series: Int = 0) {
        guard ready, !busy, !switching, !recording else { message = "相机正在准备或处理，请稍后重试"; return }
        guard !unsaved else { message = "请先保存或明确放弃上一张照片"; return }
        guard stack == .single || (!manualExposure && !liveEnabled && !flash && canBracket) else {
            message = "多帧模式需要自动曝光，请关闭闪光灯和实况"; return
        }
        guard !encoding.includesRAW || (!liveEnabled && !flash && series == 0 && stack == .single) else {
            message = "RAW 需使用标准单张拍摄"; return
        }
        if liveEnabled && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            busy = true
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    self.busy = false
                    guard self.ready else { return }
                    self.capture(look, strength: strength, tone: tone, chroma: chroma, ratio: ratio, series: series)
                }
            }
            return
        }
        remaining = series
        cancelDevelopment()
        shotDate = Date(); shotLocation = captureLocation.current
        busy = true; message = ""
        if series > 0 { message = "连拍 · \(4-series)/3" }
        let settings = Recipe(look: look, strength: strength, tone: tone, chroma: chroma,
                              ratio: ratio, portrait: portrait, encoding: encoding, seed: .random(in: .min ... .max))
        let plan = StillPlan(codec: encoding, mode: stack, flash: flash, live: liveEnabled,
                             burst: series > 0, largest: largestPhoto, recipe: settings)
        queue.async { self.performCapture(plan) }
    }
    private func performCapture(_ plan: StillPlan) {
        guard wantsRunning, session.isRunning, let device = input?.device,
              currentRequest == nil, output.connection(with: .video)?.isActive == true else {
            DispatchQueue.main.async { self.busy = false; self.message = "相机尚未准备就绪" }
            return
        }
        if plan.live && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && audioInput == nil,
           let mic = AVCaptureDevice.default(for: .audio), let audio = try? AVCaptureDeviceInput(device: mic) {
            session.beginConfiguration()
            if session.canAddInput(audio) { session.addInput(audio); audioInput = audio }
            session.commitConfiguration()
            refreshLiveSupport()
        }
        guard let connection = output.connection(with: .video), connection.isActive,
              let settings = plan.settings(output: output, device: device) else {
            refreshLiveSupport()
            DispatchQueue.main.async { self.busy = false; self.message = "当前镜头或格式不可用，请重新选择" }
            return
        }
        if connection.isVideoRotationAngleSupported(captureAngle) { connection.videoRotationAngle = captureAngle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrorCapture
        }
        if plan.mode != .single { DispatchQueue.main.async { self.message = "请保持稳定 · 0/3" } }
        let request = StillRequest(fired: { [weak self] in
            DispatchQueue.main.async { self?.shutterFeedback(plan.live ? nil : ShutterSound.Cue.select(plan.recipe)) }
        }, progress: { [weak self] count in
            if plan.mode != .single {
                DispatchQueue.main.async { self?.message = count == 3 ? "正在对齐合成…" : "请保持稳定 · \(count)/3" }
            }
        }, completed: { [weak self] result in
            guard let self else { return }
            self.queue.async {
                self.currentRequest = nil
                Task { @MainActor in await self.finishStill(result, plan: plan) }
            }
        })
        currentRequest = request
        output.capturePhoto(with: settings, delegate: request)
    }
    @MainActor private func finishStill(_ result: StillResult, plan: StillPlan) async {
        guard let original = result.anchor ?? result.raw else {
            busy = false
            message = result.error?.localizedDescription ?? "未收到有效照片"
            return
        }
        var staged: Moment?
        // Publish the original and its sidecars before any slow Vision or CI operation.
        do {
            let packet = try PhotoPacket(image: original, original: original,
                recipe: PropertyListEncoder().encode(Recipe()), date: shotDate,
                latitude: shotLocation?.coordinate.latitude, longitude: shotLocation?.coordinate.longitude,
                raw: result.raw, motion: result.motion)
            staged = try await MediaStore.shared.create(packet)
        } catch {
            // A full disk still allows a retry or a direct PhotoKit export from memory.
            message = "原片暂未写入，请留意设备空间"
        }
        let resolved = await Task.detached(priority: .userInitiated) {
            result.process(plan, original: original)
        }.value
        var motion = result.motion
        if let existing = staged, let file = existing.motion {
            motion = MediaStore.shared.file(existing, file)
            if let temp = result.motion { try? FileManager.default.removeItem(at: temp) }
        } else if let existing = staged {
            do {
                staged = try await MediaStore.shared.finishCapture(existing, image: resolved.image,
                    recipe: PropertyListEncoder().encode(resolved.recipe), fusion: resolved.fusion)
            } catch {
                message = "无法写入成片，已保留原片 · " + error.localizedDescription
                remaining = 0
                receive(original, original: original, recipe: Recipe(), raw: result.raw, archived: existing)
                return
            }
        }
        let series = result.error == nil && resolved.notice.isEmpty ? remaining : 0
        remaining = 0
        message = resolved.notice
        receive(resolved.image, original: original, recipe: resolved.recipe, fusion: resolved.fusion,
                raw: result.raw, motion: motion, series: series, archived: staged)
    }
    func discard() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let draft { try await MediaStore.shared.delete(draft) }
                else if let motion = draftMotion, unsaved { try? FileManager.default.removeItem(at: motion) }
                draft = nil; pairedDraft = false; draftMotion = nil; unsaved = false
                photo = nil; original = nil; fused = nil; rawData = nil; message = ""
            } catch { message = error.localizedDescription }
        }
    }
    func flip() { replaceLens(position: front ? .back : .front, id: nil) }
    func chooseLens(_ lens: CaptureLens) {
        guard lens.id != activeDevice?.uniqueID else { return }
        replaceLens(position: front ? .front : .back, id: lens.id)
    }
    private func replaceLens(position: AVCaptureDevice.Position, id: String?) {
        guard ready, !busy, !switching, !recording else { message = "相机正在准备或处理，请稍后重试"; return }
        switching = true
        setTorch(false)
        lockRequest = nil; locked = false
        queue.async {
            defer { DispatchQueue.main.async { self.switching = false } }
            guard let old = self.input,
                  let d = CaptureLens.devices(position).first(where: { id == nil || $0.uniqueID == id }),
                  let new = try? AVCaptureDeviceInput(device: d) else {
                DispatchQueue.main.async { self.message = "目标镜头不可用" }
                return
            }
            let preset = self.session.sessionPreset
            self.session.beginConfiguration()
            if self.output.isLivePhotoCaptureEnabled { self.output.isLivePhotoCaptureEnabled = false }
            self.session.removeInput(old)
            if self.session.canAddInput(new) { self.session.addInput(new) }
            guard self.session.inputs.contains(new), self.session.canSetSessionPreset(preset) else {
                if self.session.inputs.contains(new) { self.session.removeInput(new) }
                if self.session.canAddInput(old) { self.session.addInput(old) } else { self.input = nil }
                if self.session.canSetSessionPreset(preset) { self.session.sessionPreset = preset }
                self.configurePreviewConnection()
                self.session.commitConfiguration()
                self.refreshLiveSupport()
                DispatchQueue.main.async {
                    self.message = "当前分辨率下无法切换到此镜头"
                    if !self.session.inputs.contains(old) { self.ready = false }
                }
                return
            }
            self.session.sessionPreset = preset
            self.input = new
            self.configurePreviewConnection()
            self.session.commitConfiguration()
            self.refreshLiveSupport(); self.refreshVideoPresets(); self.configureZoom(d); self.configurePro(d)
            DispatchQueue.main.async {
                self.front = position == .front; self.flash = false; self.activeDevice = d
                self.lookSample = nil; self.filteredFrame = nil
            }
        }
    }
    private var lockRequest: UUID?
    @Published var locked = false
    @Published var marker: CGPoint?
    private var markerID = UUID()
    func showFocus(_ position: CGPoint) {
        let token = UUID()
        markerID = token
        marker = position
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if self.markerID == token { self.marker = nil }
        }
    }
    func resetPro() {
        lockRequest = nil; locked = false
        manualExposure = false; manualWhiteBalance = false
        autoFocus(); applyWhiteBalance(); applyExposure(); applyBias(0)
    }
    func lockAt(_ point: CGPoint) {
        guard !manualExposure, stack == .single else { message = "请先切换至标准自动曝光"; return }
        let ticket = UUID()
        lockRequest = ticket; locked = false
        adjustDevice { d in
            guard d.isFocusModeSupported(.autoFocus), d.isExposureModeSupported(.autoExpose),
                  d.isFocusPointOfInterestSupported, d.isExposurePointOfInterestSupported else {
                DispatchQueue.main.async { self.message = "当前镜头不支持定点锁定" }
                return
            }
            // Single-shot AF and AE lock automatically after convergence.
            d.focusPointOfInterest = point
            d.exposurePointOfInterest = point
            d.focusMode = .autoFocus
            d.exposureMode = .autoExpose
            self.checkLock(d, id: ticket, attempts: 20)
        }
    }
    private func checkLock(_ device: AVCaptureDevice, id: UUID, attempts: Int) {
        queue.asyncAfter(deadline: .now() + 0.12) {
            guard self.input?.device === device, self.wantsRunning else { return }
            let done = !device.isAdjustingFocus && !device.isAdjustingExposure &&
                device.focusMode == .locked && device.exposureMode == .locked
            DispatchQueue.main.async {
                guard self.lockRequest == id else { return }
                if done {
                    self.locked = true; self.manualFocus = true; Feedback.selection()
                } else if attempts > 1 {
                    self.checkLock(device, id: id, attempts: attempts - 1)
                } else { self.message = "对焦或曝光未锁定，请重试" }
            }
        }
    }
    func focusAt(_ point: CGPoint) {
        lockRequest = nil; locked = false
        let manual = manualExposure
        adjustDevice { d in
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus) { d.focusPointOfInterest = point; d.focusMode = .autoFocus }
            if d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) && !manual { d.exposurePointOfInterest = point; d.exposureMode = .continuousAutoExposure }
        }
    }
    func save(continueSeries: Int = 0, localOnly: Bool = false) {
        guard let data = photo, let original, unsaved, !busy else { return }
        busy = true
        Task { @MainActor in
            do {
                let packet = try makePacket(data, original: original)
                // A failed local write must not prevent emergency export to Photos.
                if draft == nil {
                    do { draft = try await MediaStore.shared.create(packet) }
                    catch { if localOnly { throw error } }
                }
                if !localOnly && !systemWriteSucceeded {
                    exportedID = try await MediaExport.photo(packet)
                    systemWriteSucceeded = true
                }
                if let draft {
                    let final = try await MediaStore.shared.update(draft, fileAway: true, systemID: exportedID)
                    sourceID = final.id
                    self.draft = nil
                    message = localOnly ? "照片已保留在 App 内" : "已保存到相册"
                } else { message = "已保存到相册，但 App 内归档失败" }
                unsaved = false
                busy = false
                if Feedback.enabled && continueSeries == 0 { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                if continueSeries > 0 && ready && !switching {
                    capture(recipe.look, strength: recipe.strength, tone: recipe.tone, chroma: recipe.chroma,
                            ratio: recipe.ratio, series: continueSeries)
                }
            } catch {
                busy = false
                message = systemWriteSucceeded ? "系统相册已保存，请重试本地归档" : error.localizedDescription
            }
        }
    }
}
