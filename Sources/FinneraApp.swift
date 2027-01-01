import AVKit
import PencilKit
import PhotosUI
import CoreLocation
import ImageIO
import MapKit
import SwiftUI
import AVFoundation
import Photos
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import CoreMotion

@main struct FinneraApp: App {
    var body: some Scene { WindowGroup { CameraScreen() } }
}

enum CameraBody: String, CaseIterable {
    case modern = "F1", digital = "C200", midnight = "C300", analog = "F35", portrait = "P85"
    var title: String {
        switch self { case .modern: return "原生"; case .digital: return "银白 CCD"; case .midnight: return "深蓝 CCD"; case .analog: return "35mm 胶片"; case .portrait: return "柔光人像" }
    }
    var look: Look {
        switch self { case .modern: return .natural; case .digital: return .ccd; case .midnight: return .warm; case .analog: return .film; case .portrait: return .portrait }
    }
    var ratio: CGFloat { self == .analog ? 2.0 / 3.0 : 3.0 / 4.0 }
}
final class CameraLevel: ObservableObject {
    private let motion = CMMotionManager()
    @Published private(set) var angle: Double = 0
    @Published private(set) var available = false
    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        available = true; motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let gravity = data?.gravity else { return }
            let raw = atan2(gravity.x, -gravity.y) * 180 / .pi
            guard raw.isFinite, hypot(gravity.x, gravity.y) > 0.15 else { self.available = false; return }
            self.available = true; self.angle = raw - (raw / 90).rounded() * 90
        }
    }
    func stop() { motion.stopDeviceMotionUpdates(); available = false }
    deinit { motion.stopDeviceMotionUpdates() }
}
struct CameraScreen: View {
    @StateObject private var camera = Camera()
    @State private var showJournal = false
    private enum Route: String, Identifiable {
        case library, board, movie, photo, collage
        var id: String { rawValue }
    }
    @State private var route: Route?
    @State private var burst = false
    @Namespace private var origin
    @AppStorage("finnera.location.enabled") private var locationEnabled = false
    @State private var showPhotoInfo = false
    @StateObject private var dualCapture = DualCaptureBridge()
    @StateObject private var level = CameraLevel()
    @AppStorage("finnera.level.enabled") private var showLevel = false
    @State private var look = Look.natural
    @State private var strength = 1.0
    @State private var tone = 0.0
    @State private var chroma = 0.0
    @State private var showOriginal = false
    @State private var bodyStyle = CameraBody.modern
    @State private var showBodies = false
    @State private var grid = false
    @AppStorage("finnera.development") private var animatePrint = true
    @AppStorage(ShutterSound.key) private var shutterEffects = true
    @AppStorage(Feedback.key) private var haptics = true
    @State private var showHistogram = false
    @State private var selectedRatio: CGFloat? = nil
    private var effectiveRatio: CGFloat? { (videoMode || camera.liveEnabled) ? nil : (selectedRatio ?? bodyStyle.ratio) }
    @AppStorage("finnera.onboarding.completed") private var tutorialDone = false
    @State private var subjectEnabled = false
    @State private var subjectAvailable = false
    @State private var splitDual = false
    @State private var dual = false
    @State private var dualChanging = false
    @State private var editing = false
    @State private var videoMode = false
    @State private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private func protectPendingWrite() {
        guard backgroundTask == .invalid, changing || recordingActive else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finnera.capture") {
            endProtection()
        }
    }
    private func endProtection() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
    @State private var recordingStarted: Date?
    @State private var timerSeconds = 0
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    private func cancelCountdown() { countdownTask?.cancel(); countdownTask = nil; countdown = 0 }
    private func triggerShutter() {
        guard camera.ready, !camera.busy, !camera.switching, !camera.unsaved, !dual, !dualChanging else {
            camera.message = camera.unsaved ? "请先保存或放弃上一张照片" : "相机尚未就绪，请稍后重试"; return
        }
        if countdown > 0 { cancelCountdown(); return }
        if timerSeconds == 0 { takePhoto(); return }
        countdown = timerSeconds
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                countdown -= 1
            }
            countdownTask = nil
            if !dual && !dualChanging && scenePhase == .active && camera.ready && !camera.busy && !camera.switching && !camera.unsaved { takePhoto() }
        }
    }
    private func takePhoto() { camera.capture(look, strength: strength, tone: tone, chroma: chroma, ratio: effectiveRatio, series: burst && !camera.liveEnabled && !camera.encoding.includesRAW && camera.stack == .single ? 3 : 0) }
    @State private var confirmDiscard = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Animation { StudioMotion.panel(reduceMotion) }
    private func cameraControlRegion(_ geometry: GeometryProxy) -> CGRect {
        let bounds = CGRect(origin: .zero, size: geometry.size)
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            var region = bounds
            for division in geometry.reservedRegions(kind: .division) {
                let f = division.frame.intersection(region)
                guard !f.isNull, !f.isEmpty else { continue }
                if f.height >= f.width {
                    region = CGRect(x: f.maxX, y: region.minY, width: max(0, region.maxX - f.maxX), height: region.height)
                } else {
                    region = CGRect(x: region.minX, y: f.maxY, width: region.width, height: max(0, region.maxY - f.maxY))
                }
            }
            for occlusion in geometry.reservedRegions(kind: .occlusion, options: .includeInactive) {
                let f = occlusion.frame.insetBy(dx: -8, dy: -8).intersection(region)
                guard !f.isNull, !f.isEmpty else { continue }
                let candidates = [
                    CGRect(x: region.minX, y: region.minY, width: region.width, height: max(0, f.minY - region.minY)),
                    CGRect(x: region.minX, y: f.maxY, width: region.width, height: max(0, region.maxY - f.maxY)),
                    CGRect(x: region.minX, y: region.minY, width: max(0, f.minX - region.minX), height: region.height),
                    CGRect(x: f.maxX, y: region.minY, width: max(0, region.maxX - f.maxX), height: region.height)
                ]
                if let best = candidates.filter({ $0.width >= 88 && $0.height >= 88 }).max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    region = best
                }
            }
            return region
        }
#endif
        return bounds
    }
    private func refreshLiveLook() { camera.updateLiveLook(look, strength: strength, tone: tone, chroma: chroma) }
    private var recordingActive: Bool { camera.recording || dualCapture.recording }
    private var changing: Bool { camera.busy || camera.switching || dualCapture.busy || dualChanging }
    private func toolIcon(_ symbol: String) -> some View { StudioSymbol(symbol) }

    @State private var panel: CameraLayout.Panel?
    @State private var lesson: ShootingLesson?
    @State private var replayGuide = false
    private func selectPanel(_ value: CameraLayout.Panel?) {
        let target = panel == value ? nil : value
        if target == .styles {
            if dual { dualCapture.view?.samplePalette() }
            else { camera.samplePalette() }
        }
        withAnimation(motion) { panel = target }
    }
    private var currentRatio: CGFloat {
        if videoMode { return 9.0 / 16.0 }
        if dual { return 3.0 / 4.0 }
        return effectiveRatio ?? 0.75
    }
    private func pressShutter() {
        if dual {
            guard let view = dualCapture.view, dualCapture.ready else { camera.message = "双摄画面尚未就绪"; return }
            if videoMode {
                if camera.pendingMovie != nil { route = .movie; return }
                view.toggleMovie(hevc: camera.hevc)
            } else if camera.unsaved { route = .photo }
            else { view.takePhoto() }
        } else if videoMode {
            if camera.pendingMovie != nil { route = .movie } else { camera.toggleRecording() }
        } else if camera.unsaved { showOriginal = false; route = .photo }
        else { triggerShutter() }
    }
    private var shutterLabel: LocalizedStringKey {
        if recordingActive { return "停止录像" }
        if videoMode { return camera.pendingMovie != nil ? "查看录像" : "开始录像" }
        if countdown > 0 { return "取消定时拍摄" }
        return camera.unsaved ? "查看照片" : "拍照"
    }
    private var shutterButton: some View {
        Button(action: pressShutter) {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 2)
                if recordingActive {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(StudioColor.recording)
                        .frame(width: 30, height: 30).transition(.opacity)
                } else {
                    Circle().fill(videoMode ? StudioColor.recording : StudioColor.camera)
                        .padding(6).transition(.opacity)
                    if countdown > 0 { Image(systemName: "xmark").foregroundStyle(.black) }
                    else if videoMode ? camera.pendingMovie != nil : camera.unsaved {
                        Image(systemName: "checkmark").font(.title2.bold()).foregroundStyle(videoMode ? Color.white : .black)
                    }
                }
            }
            .frame(width: StudioMetrics.shutter, height: StudioMetrics.shutter).contentShape(Circle())
        }
        .buttonStyle(ShutterMotion()).accessibilityLabel(shutterLabel)
        .keyboardShortcut(.space, modifiers: [])
        .disabled(changing || (!recordingActive && !(dual ? dualCapture.ready : camera.ready)))
        .animation(motion, value: recordingActive)
    }
    private var galleryButton: some View {
        Button {
            cancelCountdown()
            if camera.thumbnail != nil { showOriginal = false; route = .photo }
            else { route = .library }
        } label: {
            if let image = camera.thumbnail {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: StudioMetrics.touch, height: StudioMetrics.touch).clipShape(Circle())
            } else { StudioSymbol("photo.on.rectangle") }
        }
        .modifier(CameraTool()).disabled(recordingActive || changing)
        .accessibilityLabel(camera.thumbnail == nil ? "相册" : "查看照片")
        .contextMenu { Button("相册") { route = .library } }
        .studioSource("gallery", in: origin, reduced: reduceMotion)
    }
    private func captureDock(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            galleryButton
            Spacer(minLength: 0)
            shutterButton
            Spacer(minLength: 0)
            Button {
                cancelCountdown()
                if dual { dualCapture.view?.swapCameras() } else { camera.flip() }
            } label: { StudioSymbol(dual ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath.camera") }
                .modifier(CameraTool()).disabled(changing || (camera.recording && !dual))
                .accessibilityLabel(dual ? "交换双摄画面" : "切换摄像头")
        }.padding(.horizontal, vertical ? 0 : 8).padding(.vertical, vertical ? 8 : 0)
    }
    private var bodyPicker: some View {
        NavigationStack {
            Form {
                Section("相机收藏") {
                    ForEach(CameraBody.allCases, id: \.self) { item in
                        Button {
                            cancelCountdown()
                            withAnimation(motion) {
                                camera.liveEnabled = false
                                bodyStyle = item; look = item.look; tone = 0; chroma = 0; strength = 1
                                selectedRatio = nil; panel = nil
                            }
                            showBodies = false
                        } label: {
                            HStack(spacing: 12) {
                                Text(item.rawValue).studioReadout().frame(width: 54, alignment: .leading)
                                Text(LocalizedStringKey(item.title)).foregroundStyle(.primary)
                                Spacer()
                                if item == bodyStyle { Image(systemName: "checkmark").foregroundStyle(StudioColor.active) }
                            }.frame(minHeight: StudioMetrics.touch)
                        }.buttonStyle(.plain)
                    }
                }
                Section("取景") {
                    Toggle("构图网格", isOn: $grid)
                    Toggle("水平仪", isOn: $showLevel)
                    if camera.dataVideo { Toggle("实时亮度直方图", isOn: $showHistogram) }
                }
                Section("拍摄") {
                    Toggle("拍照显影动画", isOn: $animatePrint)
                    Toggle("触觉反馈", isOn: $haptics)
                    Toggle("风格快门音效", isOn: $shutterEffects)
                    Toggle("记录拍摄位置", isOn: $locationEnabled)
                }
                Section {
                    Button("重新查看新手教程") { replayGuide = true; showBodies = false }
                    Button("影像手账") { openLegacy = true; showBodies = false }
                }
            }.modifier(SoftCameraEdges())
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showBodies = false } } }
        }
    }
    @State private var openLegacy = false
    private func settingsClosed() {
        if replayGuide { replayGuide = false; lesson = .camera }
        if openLegacy { openLegacy = false; route = .collage }
    }
    private func changeMode(_ video: Bool) {
        guard videoMode != video else { return }
        guard !recordingActive, !changing else { camera.message = "相机正在处理，请稍后切换模式"; return }
        guard !video || dual || camera.movieAvailable else { camera.message = "当前相机不支持录像"; return }
        cancelCountdown()
        withAnimation(motion) { panel = nil }
        if video { camera.liveEnabled = false } else { camera.setTorch(false) }
        if dual { videoMode = video }
        else { camera.setVideoMode(video, quality: camera.videoQuality) { accepted in if accepted { videoMode = video } } }
        Feedback.selection()
    }
    private func openBoard() {
        guard !changing, !recordingActive else { return }
        cancelCountdown()
        panel = nil
        route = .board
    }
    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { video in
                Button { changeMode(video) } label: {
                    Text(LocalizedStringKey(video ? "录像" : "照片"))
                        .foregroundStyle(videoMode == video ? StudioColor.active : StudioColor.camera)
                        .frame(minWidth: 48, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityAddTraits(videoMode == video ? .isSelected : [])
                .disabled(video && !camera.movieAvailable && !dual)
            }
            Button(action: openBoard) {
                Text("手帐").frame(minWidth: 48, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("打开影像手帐")
                .studioSource("board", in: origin, reduced: reduceMotion)
        }
        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        .buttonStyle(.plain).disabled(recordingActive || changing)
    }
    private var modeBar: some View {
        HStack(spacing: 0) {
            if dual {
                Button { splitDual.toggle() } label: {
                    StudioSymbol(splitDual ? "rectangle.inset.filled" : "rectangle.split.2x1")
                }.modifier(CameraTool(selected: splitDual)).accessibilityLabel("双摄并排")
            } else {
                Button { selectPanel(.manual) } label: {
                    StudioSymbol(panel == .manual ? "xmark" : "slider.horizontal.3")
                }.modifier(CameraTool(selected: panel == .manual)).accessibilityLabel("专业参数")
                    .disabled(changing || !camera.ready)
            }
            Spacer(minLength: 2)
            modePicker
            Spacer(minLength: 2)
            let styles = panel == .styles || panel == .color
            Button { selectPanel(styles ? nil : .styles) } label: {
                StudioSymbol(styles ? "xmark" : "camera.filters")
            }.modifier(CameraTool(selected: styles || look != .natural))
                .accessibilityLabel("摄影风格")
                .disabled(changing || (!dual && !camera.dataVideo) || camera.liveEnabled)
        }
    }
    private var zoomStops: some View {
        let nearest = LensZoom.nearest(camera.zoom, stops: camera.stops)
        return HStack(spacing: 0) {
            ForEach(camera.stops, id: \.self) { mark in
                Button { camera.setZoom(mark, animated: true) } label: {
                    let selected = nearest == mark
                    let value = selected ? camera.zoom : mark
                    Text(Double(value).formatted(.number.precision(.fractionLength(0...1))) + "×")
                        .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(selected ? StudioColor.active : StudioColor.camera)
                        .lineLimit(1).minimumScaleFactor(0.66)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(String(format: "%g× ", Double(mark)) + NSLocalizedString(camera.zoomScaleModel.isBoundary(mark) ? "镜头节点" : "数码裁切", comment: ""))
                .accessibilityAddTraits(nearest == mark ? .isSelected : [])
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in selectPanel(.dial) })
            }
            Button { selectPanel(.dial) } label: { StudioSymbol("dial.min") }
                .buttonStyle(.plain).accessibilityLabel("变焦刻度盘")
        }.padding(.horizontal, 2).modifier(FloatingSurface())
    }
    @ViewBuilder private func panelContent(_ choice: CameraLayout.Panel) -> some View {
        ScrollView {
            Group {
                switch choice {
                case .styles:
                    LookBrowser(selection: $look, sample: dual ? dualCapture.lookSample : camera.lookSample,
                                tune: { selectPanel(.color) }, close: { selectPanel(nil) })
                case .color:
                    PalettePad(tone: $tone, chroma: $chroma, strength: $strength,
                               back: { selectPanel(.styles) }, close: { selectPanel(nil) })
                case .manual: ManualTools(camera: camera, close: { selectPanel(nil) })
                case .dial: ZoomRuler(camera: camera, close: { selectPanel(nil) })
                }
            }.padding(.horizontal, 10).padding(.vertical, 6)
        }
        .scrollBounceBehavior(.basedOnSize).modifier(SoftCameraEdges())
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: StudioMetrics.panelRadius, style: .continuous))
        .padding(.vertical, 4)
    }
    @State private var fromReview = false
    private var photoSheet: some View {
            VStack {
                HStack {
                    Button("关闭") { route = nil }
                    Button("相册") { fromReview = true }
                    if camera.canEdit {
                        Button("编辑") { editing = true }
                    }
                    Spacer()
                    Button(showOriginal ? "查看成片" : "查看原图") { withAnimation(motion) { showOriginal.toggle() } }
                }.padding()
                if let data = showOriginal ? camera.original : camera.photo, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
                }
                if showPhotoInfo {
                    VStack(alignment:.leading,spacing:8) {
                        Text(camera.shotDate.formatted(date:.long,time:.shortened)).font(.headline)
                        Text(camera.shotModel)
                        if let exif = camera.shotProperties[kCGImagePropertyExifDictionary as String] as? [String:Any] {
                            Text([exif[kCGImagePropertyExifLensModel as String].map{String(describing:$0)},exif[kCGImagePropertyExifFNumber as String].map{"ƒ/"+String(describing:$0)},exif[kCGImagePropertyExifExposureTime as String].map{String(describing:$0)+" s"},exif[kCGImagePropertyExifISOSpeedRatings as String].map{"ISO "+String(describing:$0)}].compactMap{$0}.joined(separator:" · ")).font(.caption)
                        }
                        if let data = camera.photo, let source = CGImageSourceCreateWithData(data as CFData,nil), let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] {
                            Text("\(props[kCGImagePropertyPixelWidth as String] as? Int ?? 0) × \(props[kCGImagePropertyPixelHeight as String] as? Int ?? 0) · \(ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file))").font(.caption)
                        }
                        if let exif = camera.shotProperties[kCGImagePropertyExifDictionary as String] as? [String:Any], let focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] { Text("等效焦距 \(String(describing:focal)) mm").font(.caption) }
                        if let l = camera.shotLocation {
                            PhotoLocationCard(location:l)
                            if camera.unsaved { Button("移除拍摄位置",role:.destructive) { camera.removeShotLocation() } }
                        }
                        else { Text("无拍摄位置").foregroundColor(.secondary) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding()
                }
                HStack {
                    Button("删除", role: .destructive) { confirmDiscard = true }.disabled(camera.busy)
                    Spacer()
                    Button { showPhotoInfo.toggle() } label: { Image(systemName:"info.circle") }
                    Button("影像手账") { showJournal = true }.disabled(camera.photo == nil || camera.busy)
                    Menu("保存") {
                        Button("保留在 App 内") { camera.save(localOnly: true) }
                        Button("保存到相册") { camera.save() }
                    }.disabled(camera.busy || !camera.unsaved)
                }.padding()
            }.sheet(isPresented: $fromReview) { MediaLibrary() }
            .sheet(isPresented: $editing) {
                if let data = camera.editSource {
                    DevelopView(original: data, recipe: camera.recipe) { settings in
                        showOriginal = false
                        try await camera.develop(settings)
                    }
                }
            }.confirmationDialog("放弃这张照片？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("删除照片", role: .destructive) { guard !camera.busy else { return }; camera.discard(); route = nil }
                Button("取消", role: .cancel) {}
            }.sheet(isPresented: $showJournal) {
                if let data = camera.photo, let image = UIImage(data: data) {
                    JournalEditor(photo: image, captureDate: camera.shotDate, captureLocation: camera.shotLocation)
                }
            }
    }

    private func leaveDual() {
        guard dual, !dualChanging else { return }
        dualChanging = true
        let resume = {
            withAnimation(motion) { dual = false }
            guard dualChanging else { return }
            dualChanging = false
            if scenePhase == .active && !browsing {
                camera.start()
                camera.setVideoMode(videoMode, quality: camera.videoQuality)
            }
        }
        if let view = dualCapture.view { view.stop(completion: resume) }
        else { resume() }
    }
    @ViewBuilder private var stillOptions: some View {
        if camera.lenses.count > 1 {
            Menu("镜头") {
                ForEach(camera.lenses) { lens in
                    Button { cancelCountdown(); camera.chooseLens(lens) } label: {
                        if camera.activeDevice?.uniqueID == lens.id {
                            Label(LocalizedStringKey(lens.name), systemImage: "checkmark")
                        } else { Text(LocalizedStringKey(lens.name)) }
                    }
                }
            }
        }
        if !camera.formats.isEmpty {
            Menu("照片格式") {
                ForEach(camera.formats, id: \.self) { item in
                    Button {
                        cancelCountdown()
                        if item.includesRAW {
                            burst = false; camera.liveEnabled = false; camera.flash = false; camera.stack = .single
                        }
                        camera.encoding = item
                    } label: {
                        if camera.encoding == item { Label(item.rawValue, systemImage: "checkmark") }
                        else { Text(item.rawValue) }
                    }
                }
            }
        }
        if let mp = camera.maxPhotoMP, !camera.liveEnabled && !burst && camera.stack == .single && camera.encoding != .bayer {
            Toggle("高分辨率 · 上限 \(mp) MP", isOn: $camera.largestPhoto)
        }
    }
    private var shootingMenu: some View {
                    Menu {
                        if !videoMode && !dual {
                            stillOptions
                            if !camera.liveEnabled && !camera.encoding.includesRAW && camera.stack == .single {
                                Toggle("三张连拍并存入相册", isOn: $burst)
                            }
                            if camera.canBracket && !camera.liveEnabled && !camera.encoding.includesRAW {
                                Picker("多帧拍摄", selection: $camera.stack) {
                                    ForEach(CaptureStack.allCases, id: \.self) { mode in Text(LocalizedStringKey(mode.rawValue)).tag(mode) }
                                }
                            }
                            Menu("定时拍摄") { ForEach([0, 3, 10], id: \.self) { seconds in Button { timerSeconds = seconds } label: { if timerSeconds == seconds { Label(seconds == 0 ? "关闭" : "\(seconds) 秒", systemImage: "checkmark") } else { Text(seconds == 0 ? "关闭" : "\(seconds) 秒") } } } }.disabled(countdown > 0)
                            if !camera.liveEnabled { Menu("拍摄比例") {
                                Button("相机默认") { selectedRatio = nil }
                                Button("1:1") { selectedRatio = 1 }
                                Button("4:3") { selectedRatio = 3.0 / 4.0 }
                                Button("3:2") { selectedRatio = 2.0 / 3.0 }
                                Button("16:9") { selectedRatio = 9.0 / 16.0 }
                                Button("XPan · 65:24") { selectedRatio = 24.0 / 65.0 }
                            } }
                        } else if videoMode {
                            if camera.dataVideo || dual { Toggle("HEVC · 关闭时使用 H.264", isOn: $camera.hevc) }
                            if !dual {
                            Menu("帧率") {
                                Button("自动") { camera.setFrameRate(0) }
                                ForEach(camera.frameRates, id: \.self) { rate in
                                    Button { camera.setFrameRate(rate) } label: {
                                        if camera.frameRate == rate { Label("\(rate) fps", systemImage: "checkmark") }
                                        else { Text("\(rate) fps") }
                                    }
                                }
                            }
                            Menu("录像分辨率") { ForEach(camera.videoPresets, id: \.self) { quality in Button { camera.setVideoMode(true, quality: quality) } label: { if camera.videoQuality == quality { Label(quality, systemImage: "checkmark") } else { Text(quality) } } } }
                            }
                        }
                        if subjectAvailable && !dual && camera.dataVideo {
                            Toggle("外屏取景", isOn: $subjectEnabled)
                        }
                        Button("相册") { route = .library }
                        Button("影像手账") { route = .collage }
                        Toggle("记录拍摄位置", isOn: $locationEnabled)
                        if !dual {
                            Toggle("构图网格", isOn: $grid)
                            Toggle("水平仪", isOn: $showLevel)
                            Toggle("亮度直方图", isOn: $showHistogram)
                        }
                        Toggle("拍照显影动画", isOn: $animatePrint)
                        Toggle("触觉反馈", isOn: $haptics)
                        Toggle("风格快门音效", isOn: $shutterEffects)
                    } label: { toolIcon("ellipsis") }
                        .menuStyle(.button).modifier(CameraTool()).accessibilityLabel("拍摄设置")
                        .disabled(recordingActive || changing)
    }

    private func toggleDual() {
        guard !dualChanging, !camera.switching, !camera.busy, !camera.recording, !dualCapture.recording, !dualCapture.busy else { return }
        if dual { leaveDual() }
        else {
            dualChanging = true
            camera.message = ""; camera.liveEnabled = false; cancelCountdown()
            withAnimation(motion) { panel = nil }
            camera.stop {
                guard dualChanging else { return }
                dualChanging = false
                if scenePhase == .active { withAnimation(motion) { dual = true } }
            }
        }
    }

    private var topControls: some View {
        HStack(spacing: 8) {
            if !dual {
                Button { showBodies = true } label: {
                    Text(bodyStyle.rawValue).font(.system(size: 14, weight: .semibold, design: .rounded))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.modifier(CameraTool()).accessibilityLabel("相机与设置").disabled(recordingActive || changing || dual)
            }
            if dual {
                Text("双摄").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 44)
                    .modifier(FloatingSurface())
            } else if videoMode && camera.activeDevice?.hasTorch == true {
                Button { camera.setTorch(!camera.torch) } label: { toolIcon(camera.torch ? "flashlight.on.fill" : "flashlight.off.fill") }
                    .modifier(CameraTool(selected: camera.torch)).accessibilityLabel("补光灯")
            } else if !videoMode && camera.flashAvailable && camera.stack == .single && !camera.encoding.includesRAW {
                Button { camera.flash.toggle() } label: { toolIcon(camera.flash ? "bolt.fill" : "bolt.slash") }
                    .modifier(CameraTool(selected: camera.flash)).accessibilityLabel("闪光灯")
            }
            Spacer(minLength: 0)
            if camera.liveAvailable && !dual && !videoMode && !camera.encoding.includesRAW {
                Button {
                    camera.liveEnabled.toggle()
                    if camera.liveEnabled {
                        burst = false; camera.stack = .single; panel = nil
                        look = .natural; tone = 0; chroma = 0; selectedRatio = nil
                    }
                } label: { toolIcon(camera.liveEnabled ? "livephoto" : "livephoto.slash") }
                    .modifier(CameraTool(selected: camera.liveEnabled)).accessibilityLabel("实况照片").disabled(changing)
            }
            if AVCaptureMultiCamSession.isMultiCamSupported && !recordingActive {
                Button(action: toggleDual) { toolIcon(dual ? "xmark" : "rectangle.on.rectangle") }
                    .modifier(CameraTool(selected: dual)).accessibilityLabel(dual ? "关闭双摄预览" : "开启双摄预览")
                    .disabled(changing || (!dual && !camera.ready))
            }
            if dualCapture.recording || (camera.recording && camera.dataVideo) {
                let paused = dual ? dualCapture.paused : camera.paused
                Button {
                    if dual { dualCapture.view?.pause() } else { camera.pauseMovie() }
                } label: { toolIcon(paused ? "play.fill" : "pause.fill") }
                    .modifier(CameraTool(selected: paused)).accessibilityLabel(paused ? "继续录像" : "暂停录像")
            } else {
                shootingMenu
            }
        }.modifier(CameraGlassGroup())
    }

    @ViewBuilder private var draftActions: some View {
        if camera.unsaved || camera.pendingMovie != nil {
            HStack {
                if camera.unsaved {
                    Menu {
                        Button("保留在 App 内") { camera.save(localOnly: true) }
                        Button("保存到相册") { camera.save() }
                    } label: { Label("保存", systemImage: "square.and.arrow.down") }
                }
                if camera.pendingMovie != nil {
                    Button { route = .movie } label: { Label("查看录像", systemImage: "play.rectangle") }
                }
            }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).padding(.horizontal, 12).modifier(FloatingSurface()).disabled(changing || recordingActive)
        }
    }

    @ViewBuilder private var captureStatus: some View {
                if dualChanging {
                    ProgressView("正在切换摄像头…").tint(.white).padding(12).modifier(FloatingSurface())
                }
                if camera.locked && !dual {
                    Button("AE/AF 锁定 · 解除") { camera.resetPro() }.modifier(CameraButton())
                } else if !camera.manualExposure && camera.exposureBias != 0 && !dual {
                    Button(String(format: "EV %+.1f", camera.exposureBias)) { camera.applyBias(0) }.modifier(CameraButton())
                }
                if !camera.message.isEmpty {
                    HStack {
                        Text(LocalizedStringKey(camera.message)).font(.subheadline)
                        if camera.message.contains("允许") || camera.message.contains("麦克风") || camera.message.contains("权限") {
                            Button("设置") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                        }
                        if !camera.ready && !dual && !dualChanging { Button("重试") { camera.start() } }
                        Button { camera.message = "" } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("关闭提示")
                    }.padding(.leading,12).modifier(FloatingSurface())
                }
    }
    @ViewBuilder private var imageSurface: some View {
        if dual {
            DualPreview(bridge: dualCapture, grade: Recipe(look: look, strength: strength, tone: tone, chroma: chroma),
                        split: splitDual, onPhoto: { data in
                camera.shutterFeedback(ShutterSound.Cue.select(Recipe(look: look, strength: strength)))
                camera.acceptDualPhoto(data)
            }, onMovie: camera.acceptDualMovie, onError: { camera.message = $0 }, onFailure: {
                if !dualChanging { leaveDual() }
            }).allowsHitTesting(false).overlay { DualInput(bridge: dualCapture) }
        } else {
            CameraPreview(session: camera.session, onFocus: camera.focusAt, device: camera.activeDevice,
                          onRotation: camera.updateCaptureAngle, onPreviewRotation: camera.updatePreviewAngle,
                          controls: camera)
                .allowsHitTesting(false)
                .overlay {
                    if let frame = camera.filteredFrame {
                        GeometryReader { space in
                            Image(decorative: frame, scale: 1).resizable().scaledToFill()
                                .frame(width: space.size.width, height: space.size.height).clipped()
                        }.allowsHitTesting(false)
                    }
                }
                .overlay { ViewfinderInput(camera: camera, changeMode: changeMode) }
                .overlay { viewfinderGuides.allowsHitTesting(false) }
        }
    }

    @ViewBuilder private var viewfinderGuides: some View {
        if let point = camera.marker {
            RoundedRectangle(cornerRadius: StudioMetrics.gap).stroke(StudioColor.focus, lineWidth: 1.5)
                .frame(width: 58, height: 58).position(point)
        }
        if grid {
            Canvas { context, size in
                var path = Path()
                for i in 1...2 {
                    let x = size.width * CGFloat(i) / 3, y = size.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(.white.opacity(0.55)), lineWidth: 0.5)
            }.transition(.opacity).accessibilityHidden(true)
        }
        if showLevel && level.available {
            ZStack {
                Capsule().fill(.white.opacity(0.6)).frame(width: 92, height: 2)
                Capsule().fill(abs(level.angle) < 1.5 ? StudioColor.active : .white)
                    .frame(width: 58, height: 3).rotationEffect(.degrees(level.angle))
            }.accessibilityLabel("水平仪")
        }
    }
    private func stage(_ layout: CameraLayout) -> some View {
        let frame = layout.viewport(ratio: currentRatio)
        return ZStack {
            imageSurface
            if animatePrint && !videoMode && scenePhase == .active, let print = camera.development {
                DevelopmentPreview(frame: print) {
                    if camera.development?.id == print.id { camera.cancelDevelopment() }
                }.id(print.id)
            }
            ShutterCurtain(pulse: camera.shutterPulse)
            if countdown > 0 {
                Text("\(countdown)").font(.system(size: 72, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white).allowsHitTesting(false)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(RoundedRectangle(cornerRadius: bodyStyle == .modern || dual ? 0 : StudioMetrics.innerRadius,
                                    style: .continuous))
        .position(x: frame.midX, y: frame.midY)
    }

    @ViewBuilder private func indicators(_ layout: CameraLayout) -> some View {
        VStack(spacing: 4) {
            if let lesson, panel == nil, !recordingActive, camera.message.isEmpty, !camera.unsaved {
                ScrollView {
                    GuideBanner(step: lesson, finish: { self.lesson = nil }, next: {
                        withAnimation(motion) { self.lesson = lesson.next }
                    })
                }.modifier(SoftCameraEdges()).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 124)
            } else {
                if let start = recordingStarted, recordingActive {
                    FinneraRecordingBadge(start: start,
                                          elapsed: dualCapture.recording ? dualCapture.elapsed : camera.dataVideo ? camera.movieSeconds : nil,
                                          paused: dual ? dualCapture.paused : camera.paused)
                }
                if !dual && showHistogram && camera.dataVideo && !camera.histogram.isEmpty {
                    histogram.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !dual && !videoMode && !camera.liveEnabled {
                    if camera.stack != .single {
                        Button { camera.stack = .single } label: {
                            Text(camera.stack.rawValue + " ×3").studioReadout().frame(minHeight: 44)
                        }.modifier(CameraButton()).disabled(camera.busy)
                    } else if camera.encoding.includesRAW {
                        Text(camera.encoding.rawValue).studioReadout().padding(.horizontal, 10).padding(.vertical, 5)
                            .modifier(FloatingSurface()).allowsHitTesting(false)
                    } else if burst {
                        Button("连拍 ×3 · 自动保存") { burst = false }.modifier(CameraButton()).disabled(camera.busy)
                    }
                }
            }
            Spacer(minLength: 0)
            captureStatus
            if !recordingActive { draftActions }
            if panel == nil && !dual && camera.maxZoom > camera.minZoom && layout.stage.width >= 246 &&
                (layout.stage.height >= 190 || camera.message.isEmpty && !camera.unsaved) {
                zoomStops
            }
        }.padding(.horizontal, 6).padding(.vertical, 4).placed(in: layout.stage)
    }
    private var histogram: some View {
        Canvas { context, size in
            var bars = Path()
            for (index, amount) in camera.histogram.enumerated() {
                let height = max(1, amount * size.height)
                bars.addRect(CGRect(x: CGFloat(index) * 3, y: size.height - height, width: 2, height: height))
            }
            context.fill(bars, with: .color(.white))
        }.frame(width: 96, height: 42).padding(6)
            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: StudioMetrics.innerRadius))
            .accessibilityLabel("实时亮度直方图").allowsHitTesting(false)
    }
    private func controls(_ layout: CameraLayout) -> some View {
        ZStack {
            indicators(layout)
            topControls.placed(in: layout.top)
            if let panel {
                panelContent(panel).placed(in: layout.panel)
                    .transition(StudioMotion.transition(reduced: reduceMotion, edge: layout.side ? .trailing : .bottom))
            }
            captureDock(vertical: layout.side).placed(in: layout.shutter)
            modeBar.placed(in: layout.tools)
        }
    }
    private var studio: some View {
        GeometryReader { geometry in
            let region = cameraControlRegion(geometry)
            let layout = CameraLayout(size: region.size, open: panel)
            ZStack {
                stage(layout)
                controls(layout)
            }.frame(width: region.width, height: region.height)
                .position(x: region.midX, y: region.midY)
        }
    }
    @ViewBuilder private var cameraLayers: some View {
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            ArrangementView {
                GeometryReader { geometry in
                    let region = cameraControlRegion(geometry)
                    controls(CameraLayout(size: region.size, open: panel)).placed(in: region)
                }
            } secondary: {
                GeometryReader { geometry in stage(CameraLayout(size: geometry.size, open: panel)) }
            }
            .arrangementViewStyle(.overlay)
            .sceneAccessory {
                CameraCaptureAccessory(isEnabled: $subjectEnabled) {
                    SubjectPreview(camera: camera, ratio: currentRatio, countdown: countdown)
                }
                .onAvailabilityChange { available in
                    subjectAvailable = available
                    if !available { subjectEnabled = false }
                }
            }
            .onChange(of: subjectEnabled) { _, enabled in camera.setSubjectPreview(enabled) }
            .onChange(of: camera.ready) { _, ready in if !ready { subjectEnabled = false } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { subjectEnabled = false } }
            .onDisappear { subjectEnabled = false; camera.setSubjectPreview(false) }
        } else { studio }
#else
        studio
#endif
    }
    @ViewBuilder private var root: some View {
        if !tutorialDone {
            CameraWelcome(start: { guided in
                tutorialDone = true
                lesson = guided ? .camera : nil
                startIfVisible()
            }, library: { route = .library }, board: openBoard)
        } else {
            cameraLayers
                .background(StudioColor.backdrop.ignoresSafeArea())
                .foregroundStyle(StudioColor.camera).tint(StudioColor.camera)
        }
    }

    @ViewBuilder private func destination(_ item: Route) -> some View {
        switch item {
        case .collage: JournalLibrary()
        case .board:
            FreeJournalBoard(recent: camera.unsaved ? camera.photo.flatMap { UIImage(data: $0) } : nil)
                .studioDestination("board", in: origin, reduced: reduceMotion || !tutorialDone)
        case .movie:
            if let url = camera.pendingMovie { MovieDraftView(camera: camera, url: url) }
        case .library:
            MediaLibrary()
                .studioDestination("gallery", in: origin, reduced: reduceMotion || !tutorialDone)
        case .photo:
            photoSheet.studioDestination("gallery", in: origin, reduced: reduceMotion)
        }
    }
    private var browsing: Bool { route != nil }
    private func startIfVisible() {
        guard tutorialDone && !browsing && scenePhase == .active && !dual && !dualChanging else { return }
        camera.start()
        if showLevel { level.start() }
    }
    private var monitoredCamera: some View {
        root
            .environment(\.colorScheme, .dark)
            .fullScreenCover(item: $route) { item in destination(item) }
            .sheet(isPresented: $showBodies, onDismiss: settingsClosed) { bodyPicker }
            .onChange(of: browsing) { _, visible in
                cancelCountdown()
                if visible { level.stop() }
                if dual { dualCapture.view?.setBrowsing(visible); return }
                if visible { camera.stop() }
                else { startIfVisible() }
            }
            .onChange(of: locationEnabled) { _, enabled in camera.captureLocation.enable(enabled) }
            .onChange(of: animatePrint) { _, enabled in if !enabled { camera.cancelDevelopment() } }
            .onChange(of: videoMode) { camera.cancelDevelopment() }
            .onChange(of: showHistogram) { _, enabled in camera.setHistogramEnabled(enabled) }
            .onChange(of: showLevel) { _, enabled in
                if enabled && scenePhase == .active { level.start() } else { level.stop() }
            }
            .onChange(of: camera.recording) { _, active in recordingStarted = active ? Date() : nil }
            .onChange(of: dualCapture.recording) { _, active in recordingStarted = active ? Date() : nil }
    }
    private var colorMonitoredCamera: some View {
        monitoredCamera
            .onChange(of: camera.stack) { _, mode in
                if mode != .single {
                    burst = false; camera.flash = false; camera.manualExposure = false; camera.applyExposure()
                }
            }
            .onChange(of: camera.monitoring) { refreshLiveLook() }
            .onChange(of: camera.portrait) { refreshLiveLook() }
            .onChange(of: camera.liveEnabled) { refreshLiveLook() }
            .onChange(of: look) { refreshLiveLook() }
            .onChange(of: strength) { refreshLiveLook() }
            .onChange(of: tone) { refreshLiveLook() }
            .onChange(of: chroma) { refreshLiveLook() }
    }
    var body: some View {
        colorMonitoredCamera
            .onChange(of: changing || recordingActive) { _, active in if !active { endProtection() } }
            .animation(motion, value: bodyStyle)
            .animation(motion, value: grid)
            .onAppear { startIfVisible() }
            .onDisappear { level.stop(); cancelCountdown(); if !browsing { camera.stop() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    protectPendingWrite()
                    level.stop(); cancelCountdown(); camera.stop()
                    if dual { leaveDual() }
                } else if phase == .active { startIfVisible() }
            }
    }
}

private struct FinneraRecordingBadge: View {
    let start: Date
    let elapsed: Int?
    let paused: Bool
    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let seconds = elapsed ?? max(0, Int(context.date.timeIntervalSince(start)))
            HStack(spacing: 6) {
                Image(systemName: paused ? "pause.fill" : "record.circle")
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
            }.font(.subheadline.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(paused ? Color.secondary : StudioColor.recording, in: Capsule())
        }.allowsHitTesting(false)
    }
}

private struct PhotoLocationCard: View {
    let location: CLLocation
    @State private var place = ""
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Map(initialPosition: .region(MKCoordinateRegion(center: location.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))), interactionModes: [.pan, .zoom]) {
                    Marker("拍摄位置", coordinate: location.coordinate)
                }
                .frame(height:140).clipShape(RoundedRectangle(cornerRadius:16))
            Text(place.isEmpty ? String(format:"%.5f, %.5f",location.coordinate.latitude,location.coordinate.longitude) : place).font(.caption)
        }.task(id: "\(location.coordinate.latitude),\(location.coordinate.longitude)") {
            place = ""
            if let marks = try? await CLGeocoder().reverseGeocodeLocation(location), let mark = marks.first {
                place = [mark.name,mark.locality,mark.administrativeArea,mark.country].compactMap{$0}.joined(separator:" · ")
            }
        }
    }
}
