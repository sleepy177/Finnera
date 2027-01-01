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
    var accent: Color {
        switch self { case .modern: return .white; case .digital: return .white; case .midnight: return .blue; case .analog: return .orange; case .portrait: return .pink }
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
    @State private var showJournalLibrary = false
    @State private var showBlankJournal = false
    @State private var showLibrary = false
    @State private var reviewMovie = false
    @State private var burst = false
    @Namespace private var origin
    @AppStorage("finnera.location.enabled") private var locationEnabled = false
    @State private var showPhotoInfo = false
    @StateObject private var dualCapture = DualCaptureBridge()
    @StateObject private var level = CameraLevel()
    @AppStorage("finnera.level.enabled") private var showLevel = false
    @State private var look = Look.natural
    @State private var lookCategory = "全部"
    @AppStorage("finnera.look.favorites") private var favoriteLooks = ""
    private var favoriteSet: Set<String> { Set(favoriteLooks.split(separator: "|").map(String.init)) }
    private var visibleLooks: [Look] {
        switch lookCategory {
        case "收藏": return Look.allCases.filter { favoriteSet.contains($0.rawValue) }
        case "胶片", "数码", "人像", "电影", "风景": return Look.allCases.filter { $0.category == lookCategory }
        default: return Look.allCases
        }
    }
    private func toggleFavorite(_ item: Look) {
        var set = favoriteSet
        if set.contains(item.rawValue) { set.remove(item.rawValue) } else { set.insert(item.rawValue) }
        favoriteLooks = set.sorted().joined(separator: "|")
    }
    @State private var dragStart: CGFloat?
    @State private var showDial = false
    @State private var strength = 1.0
    @State private var tone = 0.0
    @State private var chroma = 0.0
    @State private var showPalette = false
    @State private var showColorFineTune = false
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
    @State private var showTutorial = false
    @State private var tutorialPage = 0
    @State private var showPro = false
    @State private var subjectEnabled = false
    @State private var subjectAvailable = false
    @State private var splitDual = false
    @State private var dual = false
    @State private var dualChanging = false
    @State private var editing = false
    @State private var showPhoto = false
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
    private func takePhoto() { camera.capture(look, strength: strength, tone: tone, chroma: chroma, ratio: effectiveRatio, series: burst && !camera.liveEnabled && camera.stack == .single ? 3 : 0) }
    @State private var confirmDiscard = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86) }
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var sideControls: Bool { verticalSizeClass == .compact }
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
    private func captureDock(vertical: Bool) -> some View {
        AnyCameraStack(vertical: vertical) {
            if let image = camera.thumbnail {
                        Button {
                            cancelCountdown(); showOriginal = false; showPhoto = true
                        } label: {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).disabled(recordingActive || changing)
                            .accessibilityLabel("查看照片")
                            .modifier(PhotoOrigin(space: origin))
                    } else {
                        Button { showLibrary = true } label: { toolIcon("photo.on.rectangle") }.modifier(CameraTool())
                            .disabled(recordingActive || changing)
                            .accessibilityLabel("相册")
                    }
                    Spacer(minLength: 8)
                    Button { if dual { if videoMode { if camera.pendingMovie == nil { dualCapture.view?.toggleMovie(hevc: camera.hevc) } else { camera.message = "请先保存上一段录像" } } else if !camera.unsaved { dualCapture.view?.takePhoto() } else { camera.message = "请先处理上一张照片" } } else if videoMode { camera.toggleRecording() } else { triggerShutter() } } label: {
                        Circle().fill(videoMode ? Color.red : bodyStyle.accent).frame(width: 62, height: 62).overlay { if camera.recording || dualCapture.recording { RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 24, height: 24) } }.padding(5).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    }.buttonStyle(ShutterMotion()).disabled((dual ? !dualCapture.ready || dualCapture.busy : !camera.ready) || camera.busy || dualChanging).accessibilityLabel(videoMode ? ((camera.recording || dualCapture.recording) ? "停止录像" : "开始录像") : "拍照")
                    Spacer(minLength: 8)
                    Button {
                        if dual { dualCapture.view?.swapCameras() } else { camera.flip() }
                    } label: { toolIcon(dual ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath.camera") }
                        .modifier(CameraTool()).disabled(camera.busy || camera.switching || camera.recording || dualChanging || dualCapture.busy)
                        .accessibilityLabel(dual ? "交换双摄画面" : "切换摄像头")
                
        }.padding(.horizontal, vertical ? 0 : 18).padding(.vertical, vertical ? 12 : 4)
            .foregroundColor(.white).tint(.white)
            .background {
                if bodyStyle != .modern {
                    RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: bodyStyle == .digital ? [Color(white: 0.75), Color(white: 0.32)] : bodyStyle == .midnight ? [Color(red: 0.12, green: 0.20, blue: 0.33), .black] : [Color(white: 0.24), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
    }
    private var bodyPicker: some View {
            ScrollView {
                VStack(spacing: 12) {
                    Text("相机收藏").font(.title2.bold()).padding()
                    Toggle("构图网格", isOn: $grid)
                    Toggle("水平仪", isOn: $showLevel)
                    Toggle("实时亮度直方图", isOn: $showHistogram)
                    Toggle("拍照显影动画", isOn: $animatePrint)
                    Toggle("触觉反馈", isOn: $haptics)
                    Toggle("风格快门音效", isOn: $shutterEffects)
                    Button("重新查看新手教程") { showBodies = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tutorialPage = 0; showTutorial = true } }
                    ForEach(CameraBody.allCases, id: \.self) { item in
                        Button {
                            cancelCountdown()
                            withAnimation(motion) { camera.liveEnabled = false; bodyStyle = item; look = item.look; tone = 0; chroma = 0; strength = 1; selectedRatio = nil; showDial = false; showPro = false; showPalette = false; showColorFineTune = false }
                            showBodies = false
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "camera.fill").font(.system(size: 32)).foregroundColor(item.accent).frame(width: 64, height: 64).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                                VStack(alignment: .leading) { Text(LocalizedStringKey(item.rawValue)).font(.headline.monospaced()); Text(LocalizedStringKey(item.title)).font(.subheadline) }
                                Spacer()
                                if bodyStyle == item { Image(systemName: "checkmark.circle.fill") }
                            }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                        }.buttonStyle(.plain)
                    }
                }.padding(16).frame(maxWidth: 560)
            }.modifier(SoftCameraEdges())
    }

    private var photoSheet: some View {
            VStack {
                HStack {
                    Button("关闭") { showPhoto = false }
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
            }.sheet(isPresented: $editing) {
                if let data = camera.editSource {
                    DevelopView(original: data, recipe: camera.recipe) { settings in
                        showOriginal = false
                        camera.develop(settings)
                    }
                }
            }.confirmationDialog("放弃这张照片？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("删除照片", role: .destructive) { guard !camera.busy else { return }; camera.discard(); showPhoto = false }
                Button("取消", role: .cancel) {}
            }.sheet(isPresented: $showJournal) {
                if let data = camera.photo, let image = UIImage(data: data) {
                    JournalEditor(photo: image, captureDate: camera.shotDate, captureLocation: camera.shotLocation)
                }
            }
    }

    private func changeMode(_ video: Bool) {
        guard videoMode != video else { return }
        guard !camera.recording, !camera.busy, !camera.switching, !dualCapture.busy, !dualCapture.recording, !dualChanging else { camera.message = "相机正在处理，请稍后切换模式"; return }
        guard !video || dual || camera.movieAvailable else { camera.message = "当前相机不支持录像"; return }
        cancelCountdown()
        withAnimation(motion) { videoMode = video; showPalette = false; showColorFineTune = false; showDial = false; showPro = false }
        if video { camera.liveEnabled = false } else { camera.setTorch(false) }
        if !dual { camera.setVideoMode(video, quality: camera.videoQuality) }
        Feedback.selection()
    }
    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach([false, true], id: \.self) { video in
                Button { changeMode(video) } label: {
                    Text(LocalizedStringKey(video ? "录像" : "照片"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(videoMode == video ? .yellow : .white)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(videoMode == video ? .isSelected : [])
                .disabled(video && !camera.movieAvailable && !dual)
            }
            Button {
                cancelCountdown()
                withAnimation(motion) {
                    showPro = false
                    showPalette = false
                    showColorFineTune = false
                    showDial = false
                }
                showBlankJournal = true
            } label: {
                Text("手帐")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开影像手帐")
        }
        .disabled(recordingActive || dualCapture.busy || camera.busy || dualChanging || changing)
    }

    private var lookPalette: some View {
                VStack(spacing: 6) {
                    HStack {
                        Text(LocalizedStringKey(look.rawValue)).font(.subheadline.weight(.semibold))
                        Spacer()
                        Button { withAnimation(motion) { showColorFineTune.toggle() } } label: { Image(systemName:"slider.horizontal.3").frame(minWidth:44,minHeight:44) }.accessibilityLabel("精细调色")
                        Button { withAnimation(motion) { showPalette = false; showColorFineTune = false } } label: { Image(systemName:"xmark").frame(minWidth:44,minHeight:44) }.accessibilityLabel("收起摄影风格")
                    }.padding(.horizontal,8)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["全部", "收藏", "胶片", "数码", "人像", "电影", "风景"], id: \.self) { category in
                                Button { withAnimation(motion) { lookCategory = category } } label: {
                                    Text(LocalizedStringKey(category)).font(.caption.weight(lookCategory == category ? .semibold : .regular))
                                        .padding(.horizontal, 10).frame(minHeight: 44)
                                        .background(lookCategory == category ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            if visibleLooks.isEmpty { Text("长按风格即可收藏").font(.caption).padding(12) }
                            ForEach(visibleLooks, id: \.self) { item in
                                Button { withAnimation(motion) { look = item } } label: {
                                    HStack(spacing: 5) {
                                        Text(LocalizedStringKey(item.rawValue)).font(.subheadline.weight(look == item ? .bold : .regular))
                                        if favoriteSet.contains(item.rawValue) { Image(systemName: "star.fill").font(.caption2) }
                                    }.frame(minHeight: 44)
                                }.modifier(CameraButton())
                                .contextMenu {
                                    Button { toggleFavorite(item) } label: {
                                        Label(favoriteSet.contains(item.rawValue) ? "取消收藏" : "收藏风格", systemImage: "star")
                                    }
                                }
                            }
                        }.padding(4)
                    }
                }.fixedSize(horizontal: false, vertical: true).padding(8).modifier(PaletteSurface())
                    .transition(reduceMotion ? .opacity : .scale(scale:0.96,anchor:.bottom).combined(with:.opacity))
    }

    private var zoomStops: some View {
                let nearest = LensZoom.nearest(camera.zoom, stops: camera.stops)
                return HStack(spacing: 0) {
                    ForEach(camera.stops, id: \.self) { mark in
                        Button { camera.setZoom(mark, animated: true) } label: {
                            let active = nearest == mark
                            let number = active ? camera.zoom : mark
                            Text(Double(number).formatted(.number.precision(.fractionLength(0...1))) + "×")
                                .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundColor(active ? .yellow : .white)
                                .frame(width: 44, height: 44)
                                .background { if active { Circle().fill(.black.opacity(0.42)).padding(4) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(Double(mark).formatted(.number.precision(.fractionLength(0...1))) + "×")
                        .accessibilityAddTraits(nearest == mark ? .isSelected : [])
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                            withAnimation(motion) { showPro = false; showPalette = false; showDial = true }
                        })
                    }
                    Button { withAnimation(motion) { showPro = false; showPalette = false; showDial.toggle() } } label: {
                        Image(systemName: showDial ? "xmark" : "dial.min").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("变焦刻度盘")
                }.padding(.horizontal, 2).modifier(FloatingSurface())
    }

    private var zoomDial: some View {
        GeometryReader { geo in
            let center = geo.size.width / 2
            let spacing: CGFloat = 150
            let lower = max(0.01, camera.minZoom)
            let upper = max(lower, camera.maxZoom)
            let current = max(lower, camera.zoom)
            ZStack(alignment: .topLeading) {
                Path { p in
                    for i in 0...240 {
                        let value = lower * exp(CGFloat(i) * 0.035)
                        if value <= upper {
                            let x = center + spacing * log(value / current)
                            if x >= 0 && x <= geo.size.width {
                                p.move(to: CGPoint(x: x, y: 28))
                                p.addLine(to: CGPoint(x: x, y: i % 5 == 0 ? 44 : 37))
                            }
                        }
                    }
                }.stroke(.white.opacity(0.65), lineWidth: 1)
                ForEach(camera.stops, id: \.self) { mark in
                    let x = center + spacing * log(max(lower, mark) / current)
                    if x > 20 && x < geo.size.width - 20 {
                        Text(String(format: "%.1f×", Double(mark)))
                            .font(.caption2.monospacedDigit()).position(x: x, y: 56)
                    }
                }
                Rectangle().fill(.yellow).frame(width: 2, height: 20).position(x: center, y: 35)
                Text(String(format: "%.1f×", Double(current))).font(.headline.monospacedDigit())
                    .position(x: center, y: 12)
            }.clipped()
        }.frame(height: 72)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            if dragStart == nil { dragStart = camera.zoom }
            camera.setZoom((dragStart ?? camera.zoom) * exp(-v.translation.width / 150), animated: false)
        }.onEnded { _ in dragStart = nil })
        .accessibilityAdjustableAction { direction in
            camera.setZoom(camera.zoom * (direction == .increment ? 1.1 : 1 / 1.1), animated: true)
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
    private func toolIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
    }
    private var recordingActive: Bool { camera.recording || dualCapture.recording }
    private var changing: Bool { camera.busy || camera.switching || dualCapture.busy || dualChanging }

    private var shootingMenu: some View {
                    Menu {
                        if !videoMode && !dual {
                            if !camera.liveEnabled && camera.stack == .single {
                                Toggle("三张连拍并存入相册", isOn: $burst)
                            }
                            if camera.canBracket && !camera.liveEnabled {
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
                        Button("相册") { showLibrary = true }
                        Button("影像手账") { showJournalLibrary = true }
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
                        .modifier(CameraMenuStyle()).modifier(CameraTool()).accessibilityLabel("拍摄设置")
                        .disabled(recordingActive || changing)
    }

    private func toggleDual() {
        guard !dualChanging, !camera.switching, !camera.busy, !camera.recording, !dualCapture.recording, !dualCapture.busy else { return }
        if dual { leaveDual() }
        else {
            dualChanging = true
            camera.message = ""; camera.liveEnabled = false; cancelCountdown()
            withAnimation(motion) { showPro = false; showPalette = false; showDial = false }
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
                }.modifier(CameraTool()).accessibilityLabel("选择相机").disabled(recordingActive || changing || dual)
            }
            if dual {
                Text("双摄").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 44)
                    .modifier(FloatingSurface())
            } else if videoMode && camera.activeDevice?.hasTorch == true {
                Button { camera.setTorch(!camera.torch) } label: { toolIcon(camera.torch ? "flashlight.on.fill" : "flashlight.off.fill") }
                    .modifier(CameraTool(selected: camera.torch)).accessibilityLabel("补光灯")
            } else if !videoMode && camera.flashAvailable && camera.stack == .single {
                Button { camera.flash.toggle() } label: { toolIcon(camera.flash ? "bolt.fill" : "bolt.slash") }
                    .modifier(CameraTool(selected: camera.flash)).accessibilityLabel("闪光灯")
            }
            Spacer(minLength: 0)
            if camera.liveAvailable && !dual && !videoMode {
                Button {
                    camera.liveEnabled.toggle()
                    if camera.liveEnabled {
                        burst = false; camera.stack = .single; showPalette = false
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
        }.modifier(CameraGlassGroup()).padding(.top, 6)
    }

    private var modeBar: some View {
        HStack(spacing: 4) {
            if dual {
                Button { splitDual.toggle() } label: { toolIcon(splitDual ? "rectangle.inset.filled" : "rectangle.split.2x1") }
                    .modifier(CameraTool(selected: splitDual)).accessibilityLabel("双摄并排")
            } else {
                Button {
                    withAnimation(motion) { showPalette = false; showDial = false; showPro.toggle() }
                } label: { toolIcon(showPro ? "xmark" : "slider.horizontal.3") }
                    .modifier(CameraTool(selected: showPro)).accessibilityLabel("专业参数").disabled(dual || dualChanging)
            }
            Spacer(minLength: 0)
            modePicker
            Spacer(minLength: 0)
            Button {
                withAnimation(motion) { showPro = false; showDial = false; showPalette.toggle(); showColorFineTune = false }
            } label: { toolIcon(showPalette ? "xmark" : "camera.filters") }
                .modifier(CameraTool(selected: showPalette || look != .natural)).accessibilityLabel("摄影风格")
                .disabled(dualChanging || (!dual && !camera.dataVideo) || camera.liveEnabled)
        }.padding(.horizontal, 18)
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
                    Button { reviewMovie = true } label: { Label("查看录像", systemImage: "play.rectangle") }
                }
            }.font(.subheadline.weight(.semibold)).modifier(CameraButton()).disabled(changing || recordingActive)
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
    private var controlOverlay: some View {
            GeometryReader { geometry in
                let region = cameraControlRegion(geometry)
                ZStack {
            VStack(spacing: 6) {
                topControls
                if burst && camera.stack == .single && !camera.liveEnabled && !videoMode && !dual {
                    Button("连拍 ×3 · 自动保存") { burst = false }.modifier(CameraButton()).disabled(camera.busy)
                }
                if camera.stack != .single && !videoMode && !dual {
                    Button(camera.stack.rawValue + " ×3  ·  关闭") { camera.stack = .single }.modifier(CameraButton()).disabled(camera.busy)
                }
                if showHistogram && !dual {
                    HStack(spacing: 1) {
                        ForEach(Array(camera.histogram.enumerated()), id: \.offset) { item in
                            Rectangle().fill(.white.opacity(0.85)).frame(width: 3, height: max(1, item.element * 44))
                        }
                    }.frame(height: 48, alignment: .bottom).padding(8).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("实时亮度直方图")
                }
                Spacer(minLength: 0).frame(maxWidth: .infinity)
                    .overlay {
                        if dual { DualInput(bridge: dualCapture) }
                        else { ViewfinderInput(camera: camera, changeMode: changeMode) }
                    }
                captureStatus
                draftActions
                if showDial {
                zoomDial
                }
                if !dual && !showDial && !showPro && !showPalette && camera.maxZoom > camera.minZoom { zoomStops }
                if showPro {
                    FinneraProPanel(camera: camera, compact: sideControls, close: { withAnimation(motion) { showPro = false } })
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }
                if showPalette && showColorFineTune {
                    Button("返回风格") { withAnimation(motion) { showColorFineTune = false } }.modifier(CameraButton())
                    FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: sideControls)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }
                if showPalette && !camera.liveEnabled && !showColorFineTune {
                lookPalette
                }
                modeBar
                if !sideControls { captureDock(vertical: false) }
            }.padding(.horizontal, 12).padding(.bottom, 12).padding(.trailing, sideControls ? 100 : 0)
            if sideControls { HStack { Spacer(); captureDock(vertical: true).frame(width: 88).padding(8) }.transition(.opacity) }
                }.foregroundColor(.white).tint(.white).frame(width: region.width, height: region.height)
                 .position(x: region.midX, y: region.midY)
            }
    }
    private var viewfinder: some View {
        GeometryReader { proxy in
            let size = Framing.fit(proxy.size, ratio: dual ? nil : (videoMode ? 9.0 / 16.0 : effectiveRatio))
            ZStack {
                CameraPreview(session: camera.session, onFocus: camera.focusAt, device: camera.activeDevice, onRotation: camera.updateCaptureAngle, onPreviewRotation: camera.updatePreviewAngle, controls: camera)
                    .allowsHitTesting(false)
                if !dual, let frame = camera.filteredFrame {
                    GeometryReader { geo in
                        Image(decorative: frame, scale: 1).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                    }.allowsHitTesting(false)
                }
                if let point = camera.marker, !dual {
                    RoundedRectangle(cornerRadius: 8).stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 58, height: 58).position(point).allowsHitTesting(false)
                }
                if grid && !dual {
                    GeometryReader { geo in
                        Path { p in
                            for i in 1...2 {
                                let x = geo.size.width * CGFloat(i) / 3
                                let y = geo.size.height * CGFloat(i) / 3
                                p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                        }.stroke(.white.opacity(0.35), lineWidth: 0.5)
                    }.allowsHitTesting(false).transition(.opacity)
                }
            }.frame(width: size.width, height: size.height).clipped()
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }.ignoresSafeArea()
    }
    private var captureSurface: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !dual { viewfinder }
            if dual { DualPreview(bridge: dualCapture, grade: Recipe(look: look, strength: strength, tone: tone, chroma: chroma), split: splitDual, onPhoto: { data in
                camera.shutterFeedback(ShutterSound.Cue.select(Recipe(look: look, strength: strength)))
                camera.acceptDualPhoto(data)
            }, onMovie: camera.acceptDualMovie, onError: { camera.message = $0 }, onFailure: {
                if !dualChanging { leaveDual() }
            }).ignoresSafeArea().allowsHitTesting(false).transition(.opacity) }
            if animatePrint && !videoMode && scenePhase == .active, let print = camera.development {
                DevelopmentPreview(frame: print) {
                    if camera.development?.id == print.id { camera.cancelDevelopment() }
                }.id(print.id)
            }
            ShutterCurtain(pulse: camera.shutterPulse)
            if let framingRatio = effectiveRatio, !dual { FinneraFramingOverlay(ratio: framingRatio, style: bodyStyle).ignoresSafeArea() }
            if let start = recordingStarted, camera.recording || dualCapture.recording { FinneraRecordingBadge(start: start, elapsed: dualCapture.recording ? dualCapture.elapsed : camera.dataVideo ? camera.movieSeconds : nil) }
            if countdown > 0 { Text("\(countdown)").font(.system(size: 84, weight: .semibold, design: .rounded)).foregroundColor(.white).shadow(radius: 8).allowsHitTesting(false) }
            if showLevel && level.available && !dual {
                ZStack {
                    Capsule().fill(.white.opacity(0.6)).frame(width: 92, height: 2)
                    Capsule().fill(abs(level.angle) < 1.5 ? Color.green : Color.white).frame(width: 58, height: 3).rotationEffect(.degrees(level.angle))
                }.allowsHitTesting(false).accessibilityLabel("水平仪")
            }
        }
    }
    private var retroCamera: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let metal: Color = bodyStyle == .digital ? Color(white: 0.62) : bodyStyle == .midnight ? Color(red: 0.14, green: 0.22, blue: 0.35) : bodyStyle == .analog ? Color(white: 0.20) : Color(red: 0.34, green: 0.23, blue: 0.29)
            let bezel: CGFloat = 16
            AnyCameraStack(vertical: !landscape) {
                VStack(spacing: 8) {
                    HStack {
                        Text(bodyStyle.rawValue).font(.headline.monospaced()).tracking(2)
                        Circle().fill(recordingActive ? Color.red : bodyStyle.accent).frame(width: 7, height: 7).accessibilityHidden(true)
                        Spacer()
                        Button { showBodies = true } label: { Image(systemName: "camera.aperture").frame(width: 44, height: 44) }
                            .disabled(recordingActive || changing)
                    }
                    ZStack {
                        captureSurface
                        ViewfinderInput(camera: camera, changeMode: changeMode)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: bezel - 6, style: .continuous))
                    .padding(6)
                    .background(.black, in: RoundedRectangle(cornerRadius: bezel, style: .continuous))
                    .layoutPriority(1)
                    HStack {
                        Text(bodyStyle.title).font(.caption.monospaced())
                        Spacer()
                        Text(recordingActive ? "REC" : videoMode ? "VIDEO" : "PHOTO").font(.caption.monospaced()).foregroundStyle(recordingActive ? Color.red : Color.white)
                    }
                }
                VStack(spacing: 8) {
                    captureStatus
                    draftActions
                    if showPalette {
                        if showColorFineTune {
                            Button("返回风格") { showColorFineTune = false }
                            FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: true)
                        } else { lookPalette }
                    }
                    if showPro { FinneraProPanel(camera: camera, compact: true, close: { showPro = false }) }
                    HStack(spacing: 12) {
                        Button { withAnimation(motion) { showPalette = false; showColorFineTune = false; showPro.toggle() } } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                            .accessibilityLabel("专业参数").disabled(recordingActive || changing)
                        Button { camera.setZoom(max(camera.minZoom, camera.zoom / 1.25), animated: true) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44) }.accessibilityLabel("缩小").disabled(camera.zoom <= camera.minZoom || changing)
                        Button { camera.setZoom(min(camera.maxZoom, camera.zoom * 1.25), animated: true) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44) }.accessibilityLabel("放大").disabled(camera.zoom >= camera.maxZoom || changing)
                        Button { withAnimation(motion) { showPro = false; showPalette.toggle(); showColorFineTune = false } } label: { Image(systemName: "camera.filters").frame(width: 44, height: 44) }
                            .accessibilityLabel("摄影风格").disabled(camera.liveEnabled || !camera.dataVideo || changing)
                    }.buttonStyle(.bordered).buttonBorderShape(.circle)
                    Text(String(format: "%.1f×", Double(camera.zoom))).font(.caption.monospacedDigit()).accessibilityLabel("当前变焦倍率")
                    modePicker
                    captureDock(vertical: false)
                }.frame(maxWidth: landscape ? 300 : .infinity)
            }
            .padding(16)
            .background(LinearGradient(colors: [metal, metal.opacity(0.65), .black], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .padding(8)
            .foregroundColor(.white)
        }.background(Color.black.ignoresSafeArea())
    }
    private var nativeCameraLayout: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topControls.padding(.horizontal, 12).padding(.bottom, 8)
                ZStack(alignment: .bottom) {
                    captureSurface
                    ViewfinderInput(camera: camera, changeMode: changeMode)
                    VStack(spacing: 4) {
                        captureStatus
                        draftActions
                        if !showPro && !showPalette && camera.maxZoom > camera.minZoom {
                            if showDial { zoomDial } else { zoomStops }
                        }
                    }.padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)
                .frame(height: min(geo.size.width / (videoMode ? 9.0 / 16.0 : (effectiveRatio ?? 3.0 / 4.0)), max(100, geo.size.height - 220)))
                .clipped()
                Spacer(minLength: 0)
                if showPro {
                    FinneraProPanel(camera: camera, compact: true, close: { showPro = false })
                } else if showPalette {
                    if showColorFineTune {
                        Button("返回风格") { showColorFineTune = false }
                        FinneraColorFineTune(tone: $tone, chroma: $chroma, strength: $strength, compact: true)
                    } else { lookPalette }
                }
                HStack {
                    Button { withAnimation(motion) { showPro.toggle(); showPalette = false } } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 48, height: 48)
                    }.buttonStyle(.plain).accessibilityLabel("专业参数")
                    Spacer()
                    Button {
                        if videoMode { camera.toggleRecording() } else { triggerShutter() }
                    } label: {
                        Circle().fill(videoMode ? Color.red : Color.white)
                            .frame(width: 66, height: 66)
                            .overlay { if camera.recording { RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 24, height: 24) } }
                            .padding(5).overlay(Circle().strokeBorder(.gray, lineWidth: 2))
                    }.buttonStyle(ShutterMotion()).disabled(!camera.ready || camera.busy || camera.switching)
                    .accessibilityLabel(videoMode ? "录像" : "拍照")
                    Spacer()
                    Button { withAnimation(motion) { showPro = false; showPalette.toggle(); showColorFineTune = false } } label: {
                        Image(systemName: "circle.grid.3x3.fill").frame(width: 48, height: 48)
                    }.buttonStyle(.plain).accessibilityLabel("摄影风格").disabled(camera.liveEnabled || !camera.dataVideo)
                }.padding(.horizontal, 24).padding(.vertical, 8)
                HStack(spacing: 8) {
                    Button {
                        if camera.thumbnail != nil { showOriginal = false; showPhoto = true } else { showLibrary = true }
                    } label: {
                        if let image = camera.thumbnail {
                            Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(Circle())
                        } else { Image(systemName: "photo").frame(width: 44, height: 44) }
                    }.buttonStyle(.plain).disabled(recordingActive || changing)
                    Spacer(minLength: 0)
                    modePicker.padding(.horizontal, 8).background(.white.opacity(0.08), in: Capsule())
                    Spacer(minLength: 0)
                    Button { camera.flip() } label: { Image(systemName: "arrow.triangle.2.circlepath").frame(width: 44, height: 44) }
                        .buttonStyle(.plain).disabled(recordingActive || changing).accessibilityLabel("切换摄像头")
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }.foregroundColor(.white)
        }.background(Color.black.ignoresSafeArea())
    }
    @ViewBuilder private var cameraLayers: some View {
        if bodyStyle != .modern && !dual { retroCamera } else if !dual && !sideControls { nativeCameraLayout } else {
#if FINNERA_DUO_SDK
        if #available(iOS 27.1, *) {
            ArrangementView {
                controlOverlay
            } secondary: {
                captureSurface
            }
            .arrangementViewStyle(.overlay)
            .sceneAccessory {
                CameraCaptureAccessory(isEnabled: $subjectEnabled) {
                    SubjectPreview(camera: camera, ratio: videoMode ? 9.0 / 16.0 : effectiveRatio, countdown: countdown)
                }
                .onAvailabilityChange { available in
                    subjectAvailable = available
                    if !available { subjectEnabled = false }
                }
            }
            .onChange(of: subjectEnabled) { camera.setSubjectPreview($0) }
            .onChange(of: camera.ready) { if !$0 { subjectEnabled = false } }
            .onChange(of: scenePhase) { if $0 != .active { subjectEnabled = false } }
            .onDisappear { subjectEnabled = false; camera.setSubjectPreview(false) }
        } else {
            captureSurface.overlay { controlOverlay }
        }
#else
        captureSurface.overlay { controlOverlay }
#endif
        }
    }
    private var presentedCamera: some View {
        cameraLayers
            .sheet(isPresented: $showJournalLibrary) { JournalLibrary() }
            .fullScreenCover(isPresented: $showBlankJournal) {
                FreeJournalBoard(recent: camera.unsaved ? camera.photo.flatMap { UIImage(data: $0) } : nil)
            }
            .sheet(isPresented: $reviewMovie) {
                if let url = camera.pendingMovie { MovieDraftView(camera: camera, url: url) }
            }
            .sheet(isPresented: $showLibrary) { MediaLibrary() }
            .sheet(isPresented: $showPhoto) { photoSheet.modifier(PhotoDestination(space: origin)) }
            .sheet(isPresented: $showBodies) { bodyPicker }
            .fullScreenCover(isPresented: $showTutorial, onDismiss: tutorialDismissed) { tutorialContent }
    }
    private var tutorialContent: some View {
        FinneraTutorial(page: $tutorialPage, camera: camera, finish: {
            tutorialDone = true
            showTutorial = false
        }, selectedLook: look, selectedStrength: strength, selectedTone: tone, selectedChroma: chroma)
    }
    private func tutorialDismissed() {
        tutorialDone = true
        if scenePhase == .active && !dual { camera.start() }
    }
    private var browsing: Bool { showLibrary || showJournalLibrary || showBlankJournal || reviewMovie || showPhoto }
    private var monitoredCamera: some View {
        presentedCamera
            .onChange(of: browsing) { visible in
                cancelCountdown()
                if dual { dualCapture.view?.setBrowsing(visible); return }
                if visible { camera.stop() }
                else if scenePhase == .active && !dual { camera.start() }
            }
            .onChange(of: locationEnabled) { camera.captureLocation.enable($0) }
            .onChange(of: animatePrint) { if !$0 { camera.cancelDevelopment() } }
            .onChange(of: videoMode) { _ in camera.cancelDevelopment() }
            .onChange(of: showHistogram) { camera.setHistogramEnabled($0) }
            .onChange(of: showLevel) { enabled in
                if enabled && scenePhase == .active { level.start() } else { level.stop() }
            }
            .onChange(of: camera.switching) { active in
                if active { showDial = false }
                if !active && videoMode && !dual { camera.setVideoMode(true, quality: camera.videoQuality) }
            }
            .onChange(of: camera.recording) { active in recordingStarted = active ? Date() : nil }
            .onChange(of: dualCapture.recording) { active in recordingStarted = active ? Date() : nil }
    }
    private var colorMonitoredCamera: some View {
        monitoredCamera
            .onChange(of: camera.stack) { mode in
                if mode != .single { burst = false; camera.flash = false; camera.manualExposure = false; camera.applyExposure() }
            }
            .onChange(of: camera.monitoring) { _ in refreshLiveLook() }
            .onChange(of: camera.portrait) { _ in refreshLiveLook() }
            .onChange(of: camera.liveEnabled) { _ in refreshLiveLook() }
            .onChange(of: look) { _ in refreshLiveLook() }
            .onChange(of: strength) { _ in refreshLiveLook() }
            .onChange(of: tone) { _ in refreshLiveLook() }
            .onChange(of: chroma) { _ in refreshLiveLook() }
    }
    var body: some View {
        colorMonitoredCamera
            .onChange(of: changing || recordingActive) { _, active in if !active { endProtection() } }
            .animation(motion, value: bodyStyle)
            .animation(motion, value: grid)
            .preferredColorScheme(.dark)
            .onAppear {
                if showLevel { level.start() }
                if !tutorialDone { showTutorial = true } else if !browsing && !dual && !dualChanging && scenePhase == .active { camera.start() }
            }
            .onDisappear { level.stop(); cancelCountdown(); camera.stop() }
            .onChange(of: scenePhase) { phase in
                if phase == .background {
                    protectPendingWrite()
                    level.stop(); cancelCountdown(); camera.stop()
                    if dual { leaveDual() }
                }
                else if phase == .active {
                    if showLevel { level.start() }
                    if tutorialDone && !showTutorial && !browsing && !dual && !dualChanging { camera.start() }
                }
            }
    }
}
private struct CameraGlassGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) { content }
        } else { content }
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

struct SoftCameraEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom]) }
        else { content }
    }
}

struct PaletteSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28)) }
        else { content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28)) }
    }
}
struct ShutterMotion: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.91 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct AnyCameraStack<Content: View>: View {
    let vertical: Bool
    let content: Content
    init(vertical: Bool, @ViewBuilder content: () -> Content) { self.vertical = vertical; self.content = content() }
    var body: some View {
        if vertical { VStack(spacing: 8) { content } }
        else { HStack(spacing: 8) { content } }
    }
}

private struct PhotoLocationCard: View {
    let location: CLLocation
    @State private var region = MKCoordinateRegion()
    @State private var place = ""
    private struct Pin: Identifiable { let id = UUID(); let coordinate: CLLocationCoordinate2D }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Map(coordinateRegion:$region,interactionModes:[.pan,.zoom],annotationItems:[Pin(coordinate:location.coordinate)]) { pin in MapMarker(coordinate:pin.coordinate) }
                .frame(height:140).clipShape(RoundedRectangle(cornerRadius:16))
            Text(place.isEmpty ? String(format:"%.5f, %.5f",location.coordinate.latitude,location.coordinate.longitude) : place).font(.caption)
        }.task(id: "\(location.coordinate.latitude),\(location.coordinate.longitude)") {
            region = MKCoordinateRegion(center:location.coordinate,span:MKCoordinateSpan(latitudeDelta:0.012,longitudeDelta:0.012))
            place = ""
            if let marks = try? await CLGeocoder().reverseGeocodeLocation(location), let mark = marks.first {
                place = [mark.name,mark.locality,mark.administrativeArea,mark.country].compactMap{$0}.joined(separator:" · ")
            }
        }
    }
}

private struct FinneraTutorial: View {
    @Binding var page: Int
    @ObservedObject var camera: Camera
    @State private var practiceCamera = false
    @State private var originalZoom: CGFloat = 1
    @State private var originalBias: Float = 0
    @State private var originalLook: Look = .natural
    @State private var sampleFrame: UIImage?
    @State private var practiceDual = false
    @StateObject private var practiceBridge = DualCaptureBridge()
    @State private var practiceCanvas = PKCanvasView()
    @State private var insetOffset = CGSize.zero
    @State private var insetScale: CGFloat = 1
    @State private var insetBase: CGFloat = 1
    let finish: () -> Void
    let selectedLook: Look
    let selectedStrength: Double
    let selectedTone: Double
    let selectedChroma: Double
    @State private var sampleTone = 0.0
    @State private var sampleChroma = 0.0
    @State private var sampleStrength = 1.0
    @State private var sampleBody = CameraBody.modern
    @State private var sampleLook = 0
    @State private var sampleZoom = 1.0
    @State private var sampleNote = ""
    @State private var sampleLive = false
    @State private var sampleDual = false
    @State private var sampleExposure = 0.0
    private let titles = ["欢迎使用 Finnera","取景与变焦","摄影风格与调色盘","对焦与曝光","双摄构图","实况照片","影像手账","照片信息与隐私","特殊相机","照片与录像"]
    private let icons = ["camera.aperture","camera","camera.filters","slider.horizontal.3","rectangle.on.rectangle","livephoto","pencil.and.outline","info.circle","camera.aperture","photo.on.rectangle"]
    private let details = ["在设备上完成拍摄与创作。","切换照片与录像，点击取景对焦，捏合或选择焦段。","点击摄影风格展开分类，长按收藏；精细调色可调整强度、影调和色彩。","在专业面板调节设备支持的 ISO、快门、曝光、对焦与白平衡。","支持的设备可开启双摄，拖动、捏合小窗，双击交换主副画面。","支持的拍摄配置可开启实况照片；开启后部分风格和画幅不可用。","拍摄后打开照片预览，进入影像手账，添加手写、文字、装饰与拼贴，再独立保存。","点击照片信息按钮查看机型、摄影参数和位置。定位默认关闭，可在设置中授权。","点击顶部相机型号选择原生、CCD、胶片或人像相机。特殊机身具有独立布局。","底部选择照片或录像，中央快门拍摄，左下角查看照片，右下角切换镜头。"]
    private let chapters = [1, 2, 8, 3, 6]
    private let chapterTitles = ["全新 Finnera 相机", "拍出专属风格", "不止一种相机", "掌控每一刻", "把照片变成记忆"]
    private let chapterDetails = ["点击取景对焦，滑动焦段，让拍摄回归直觉。", "选择胶片或数码风格，在调色盘中找到自己的色彩。", "从原生相机到复古 CCD，选择不同的机身与成像风格。", "调整曝光，探索双摄构图与实况照片。", "拍摄、编辑、手写记录。定位与其他权限由你决定。"]
    private var lesson: Int { chapters[min(max(page, 0), chapters.count - 1)] }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { endPractice(); finish() } label: {
                    Image(systemName: "xmark").font(.system(size: 17)).frame(width: 44, height: 44)
                }.accessibilityLabel("关闭教程")
                Spacer()
                Button(page == chapters.count - 1 ? "开始拍摄" : "下一项") {
                    if page >= chapters.count - 1 { endPractice(); finish() }
                    else { withAnimation(.easeInOut(duration: 0.25)) { page += 1 } }
                }.frame(minHeight: 44)
            }.buttonStyle(.plain).padding(.horizontal, 16)
            TabView(selection: $page) {
                ForEach(chapters.indices, id: \.self) { index in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            Text(chapterTitles[index]).font(.largeTitle.bold())
                            Text(chapterDetails[index]).font(.body).foregroundStyle(.white.opacity(0.78))
                            VStack(spacing: 20) {
                                demo(chapters[index])
                                if index == 3 { demo(4); demo(5) }
                                if index == 4 { demo(7); demo(9) }
                            }.frame(maxWidth: 440).frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        }.frame(maxWidth: 560).padding(.horizontal, 28).padding(.top, 30).frame(maxWidth: .infinity, alignment: .top)
                    }.modifier(SoftCameraEdges()).tag(index)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 0) {
                ForEach(chapters.indices, id: \.self) { index in
                    Button { withAnimation(.easeInOut(duration: 0.25)) { page = index } } label: {
                        Circle().fill(page == index ? Color.white : Color.white.opacity(0.35))
                            .frame(width: 8, height: 8).frame(width: 24, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("第 \(index + 1) 页")
                        .accessibilityAddTraits(page == index ? .isSelected : [])
                }
            }.padding(.bottom, 12)
        }.background(Color(white: 0.125).ignoresSafeArea())
        .foregroundColor(.white).preferredColorScheme(.dark)
        .onAppear { page = min(max(page, 0), chapters.count - 1) }
        .onDisappear { endPractice() }
        .onChange(of: sampleTone) { _ in refreshPracticeGrade() }
        .onChange(of: sampleChroma) { _ in refreshPracticeGrade() }
        .onChange(of: sampleStrength) { _ in refreshPracticeGrade() }
        .onChange(of: page) { _ in Feedback.selection(); endPractice() }
        .onChange(of: sampleZoom) { value in if practiceCamera && lesson == 1 { camera.setZoom(CGFloat(value), animated: false) } }
        .onChange(of: sampleExposure) { value in if practiceCamera && lesson == 3 { camera.applyBias(Float(value)) } }
        .onChange(of: sampleLook) { _ in if practiceCamera && lesson == 2 { refreshPracticeGrade(); Feedback.selection() } }
    }
    private func refreshPracticeGrade() {
        guard practiceCamera, lesson == 2 else { return }
        camera.updateLiveLook([.natural,.film,.ccd,.portrait][sampleLook], strength: sampleStrength, tone: sampleTone, chroma: sampleChroma)
    }
    private func beginPractice() {
        originalZoom = camera.zoom; originalBias = camera.exposureBias
        sampleZoom = Double(camera.zoom); sampleExposure = Double(camera.exposureBias)
        practiceCamera = true; camera.start()
        refreshPracticeGrade()
    }
    private func endPractice() {
        if practiceCamera {
            camera.setZoom(originalZoom,animated:false); camera.applyBias(originalBias)
            camera.updateLiveLook(selectedLook,strength:selectedStrength,tone:selectedTone,chroma:selectedChroma)
            camera.stop(); practiceCamera = false
        }
        practiceDual = false
    }
    private var practicePreview: some View {
        CameraPreview(session:camera.session,onFocus:{ camera.focusAt($0) },device:camera.activeDevice,onRotation:{ camera.updateCaptureAngle($0) },onPreviewRotation:{ camera.updatePreviewAngle($0) })
            .overlay { if lesson == 2, let frame = camera.filteredFrame { Image(decorative:frame,scale:1).resizable().scaledToFill().allowsHitTesting(false) } }
            .frame(height:180).clipped().clipShape(RoundedRectangle(cornerRadius:18))
    }
    @ViewBuilder private func demo(_ index:Int) -> some View {
        switch index {
        case 1:
            VStack {
                if practiceCamera {
                    CameraPreview(session:camera.session,onFocus:{ camera.focusAt($0) },device:camera.activeDevice,onRotation:{ camera.updateCaptureAngle($0) },onPreviewRotation:{ camera.updatePreviewAngle($0) })
                        .frame(height:180).clipShape(RoundedRectangle(cornerRadius:18))
                    Text("点击取景画面练习对焦").font(.caption)
                } else { Button("开启真实取景练习") { beginPractice() }.modifier(CameraButton()) }
                Text(String(format:"%.1f×",sampleZoom)).font(.title.monospacedDigit()); Slider(value:$sampleZoom,in:Double(min(camera.minZoom,camera.maxZoom))...Double(max(camera.minZoom+0.01,camera.maxZoom))); Text("试试调整焦段").font(.caption) }.padding().modifier(PaletteSurface())
        case 2:
            VStack {
                if practiceCamera { practicePreview } else { Button("开启实时滤镜对比") { beginPractice() }.modifier(CameraButton()) }
                Picker("风格示意",selection:$sampleLook) { ForEach(0..<4) { i in Text(["原色","胶片","CCD","人像"][i]).tag(i) } }.pickerStyle(.segmented)
                FinneraColorFineTune(tone: $sampleTone, chroma: $sampleChroma, strength: $sampleStrength, compact: true)
                Text("使用真实取景与相机滤镜，不拍摄或保存照片").font(.caption)
            }.padding().modifier(PaletteSurface())
        case 3:
            VStack { if practiceCamera { practicePreview } else { Button("开启实时曝光练习") { beginPractice() }.modifier(CameraButton()) }; Text(String(format:"EV %+.1f",sampleExposure)).monospacedDigit(); Slider(value:$sampleExposure,in:Double(min(camera.minBias,-0.01))...Double(max(camera.maxBias,0.01))); Text("试试调整曝光补偿").font(.caption) }.padding().modifier(PaletteSurface())
        case 4:
            VStack { ZStack(alignment:sampleDual ? .bottomLeading : .topTrailing) { RoundedRectangle(cornerRadius:16).fill(Color.gray.opacity(0.3)); RoundedRectangle(cornerRadius:10).fill(Color.gray).frame(width:70*insetScale,height:90*insetScale).padding(8).offset(insetOffset).gesture(DragGesture().onChanged { v in insetOffset = CGSize(width:min(0,max(-160,v.translation.width)),height:min(55,max(0,v.translation.height))) }).simultaneousGesture(MagnificationGesture().onChanged { v in insetScale = min(1.4,max(0.6,insetBase*v)) }.onEnded { _ in insetBase = insetScale }) }.frame(height:160); Button("交换画面示意") { withAnimation { sampleDual.toggle() } }.modifier(CameraButton()) }
        case 5:
            Toggle("实况开关示意",isOn:$sampleLive).padding().modifier(PaletteSurface())
        case 6:
            VStack { TextField("试写一句笔记",text:$sampleNote).textFieldStyle(.roundedBorder); ZStack { RoundedRectangle(cornerRadius:12).fill(Color.gray.opacity(0.3)); Text(sampleNote.isEmpty ? "今天的记忆" : sampleNote).font(.custom("Noteworthy-Bold",size:22)); JournalCanvas(canvas:practiceCanvas) }.frame(height:150).onAppear { practiceCanvas.tool = PKInkingTool(.pen,color:.white,width:4) }; Button("清除练习笔迹") { practiceCanvas.drawing = PKDrawing() } }.padding().modifier(PaletteSurface())
        case 7:
            Label("定位需主动授权",systemImage:"location.slash").padding().modifier(PaletteSurface())
        case 8:
            VStack {
                ForEach(CameraBody.allCases, id: \.self) { item in
                    Button { sampleBody = item } label: {
                        HStack { Text(item.rawValue).font(.system(.body, design: .monospaced)); Text(item.title); Spacer(); if sampleBody == item { Image(systemName: "checkmark.circle.fill") } }
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                Text("此处仅练习选择，不改变正式相机设置").font(.caption)
            }.padding().modifier(PaletteSurface())
        case 9:
            Label("照片与录像使用底部模式选择器", systemImage: "camera")
            Label("拍摄后可查看、编辑或保存", systemImage: "photo")
        default:
            EmptyView()
        }
    }
}


private struct FinneraColorFineTune: View {
    @Binding var tone: Double
    @Binding var chroma: Double
    @Binding var strength: Double
    let compact: Bool
    @State private var textureTab = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach([false, true], id: \.self) { texture in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { textureTab = texture }
                    } label: {
                        Text(texture ? "强度" : "调色盘")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background { if textureTab == texture { Capsule().fill(.white.opacity(0.16)) } }
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(.black.opacity(0.4), in: Capsule())
            HStack(spacing: 16) {
                if textureTab {
                    VStack(spacing: 12) {
                        Text("风格强度").font(.caption)
                        Text("\(Int(strength * 100))").font(.title2.monospacedDigit())
                        Slider(value: $strength, in: 0...1).tint(.white).accessibilityLabel("风格强度")
                    }.frame(height: 110)
                } else {
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(
                                LinearGradient(colors: [Color(red: 0.88, green: 0.79, blue: 0.67), Color(white: 0.48), Color(red: 0.16, green: 0.19, blue: 0.25)], startPoint: .topTrailing, endPoint: .bottomLeading))
                            // Distance-responsive grid adapted from XYSlider by Andrew Janson (MIT).
                            Canvas { context, size in
                                let point = CGPoint(x: 8 + (size.width - 16) * CGFloat((chroma + 1) / 2), y: 8 + (size.height - 16) * CGFloat((1 - tone) / 2))
                                for row in 0...10 {
                                    for col in 0...10 {
                                        let pos = CGPoint(x: 8 + (size.width - 16) * CGFloat(col) / 10, y: 8 + (size.height - 16) * CGFloat(row) / 10)
                                        let distance = hypot(pos.x - point.x, pos.y - point.y)
                                        let scale = max(1, 2 - distance / 50)
                                        let opacity = row == 5 || col == 5 ? 0.75 : Double(max(0.2, 1 - distance / 100)) * 0.65
                                        let radius = 0.65 * scale
                                        context.fill(Path(ellipseIn: CGRect(x: pos.x - radius, y: pos.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(opacity)))
                                    }
                                }
                            }
                            Circle().fill(.white).frame(width: 11, height: 11)
                                .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
                                .position(x: 8 + (w - 16) * CGFloat((chroma + 1) / 2), y: 8 + (h - 16) * CGFloat((1 - tone) / 2))
                        }.clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            chroma = min(1, max(-1, Double((v.location.x - 8) / max(1, w - 16)) * 2 - 1))
                            tone = min(1, max(-1, 1 - Double((v.location.y - 8) / max(1, h - 16)) * 2))
                        })
                        .accessibilityLabel("影调与色彩调色盘")
                    }.frame(width: 110, height: 110)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("影调").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%+d", Int(tone * 100))).font(.headline.monospacedDigit())
                        Text("色彩").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%+d", Int(chroma * 100))).font(.headline.monospacedDigit())
                    }
                    Spacer(minLength: 0)
                }
                Button { tone = 0; chroma = 0; strength = 1 } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("重置调色")
            }
        }.padding(12).frame(maxWidth: 340)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22))
        .foregroundColor(.white)
    }
}

private struct FinneraProPanel: View {
    @ObservedObject var camera: Camera
    let compact: Bool
    let close: () -> Void
    var body: some View {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Text("专业参数").font(.headline); Spacer(); Button { close() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) } }
                            
                    if !camera.liveEnabled && camera.dataVideo {
                        Section(header: Text("人像 · Vision 软件处理")) {
                            Text("自然美肤")
                            Slider(value: $camera.portrait.skin, in: 0...1).accessibilityLabel("自然美肤")
                            Text("背景虚化")
                            Slider(value: $camera.portrait.blur, in: 0...1).accessibilityLabel("背景虚化")
                            Button("关闭人像处理") { camera.portrait = PortraitSettings() }
                        }
                    }
                    if camera.dataVideo {
                        Toggle("高光警示", isOn: $camera.monitoring.clipping)
                        Toggle("峰值对焦", isOn: $camera.monitoring.peaking)
                    }
                    Button("恢复自动参数") { camera.resetPro() }
                    Section(header: Text("曝光")) {
                        if camera.maxBias > camera.minBias && !camera.manualExposure {
                            Text(String(format: "EV %+.1f", camera.exposureBias))
                            Slider(value: Binding(get: { camera.exposureBias }, set: { camera.applyBias($0) }), in: camera.minBias...camera.maxBias)
                        }
                        if camera.manualSupported {
                            Toggle("手动曝光", isOn: $camera.manualExposure).onChange(of: camera.manualExposure) { _ in camera.applyExposure() }
                            if camera.manualExposure {
                                Text("ISO \(Int(camera.iso))")
                                if camera.maxISO > camera.minISO {
                                    Slider(value: $camera.iso, in: camera.minISO...camera.maxISO).onChange(of: camera.iso) { _ in camera.applyExposure() }
                                }
                                Text(String(format: "快门 %.4f 秒", camera.shutter))
                                if camera.maxShutter > camera.minShutter && camera.minShutter > 0 {
                                    Slider(value: Binding(get: { log(max(camera.shutter, camera.minShutter)) }, set: { camera.shutter = exp($0); camera.applyExposure() }), in: log(camera.minShutter)...log(camera.maxShutter))
                                }
                            }
                        }
                    }
                    if camera.whiteBalanceSupported {
                        Section(header: Text("白平衡")) {
                            Toggle("手动白平衡", isOn: $camera.manualWhiteBalance).onChange(of: camera.manualWhiteBalance) { _ in camera.applyWhiteBalance() }
                            if camera.manualWhiteBalance {
                                Text("色温 \(Int(camera.temperature)) K")
                                Slider(value: $camera.temperature, in: 2500...10000).onChange(of: camera.temperature) { _ in camera.applyWhiteBalance() }
                                Text("色调 \(Int(camera.tint))")
                                Slider(value: $camera.tint, in: -100...100).onChange(of: camera.tint) { _ in camera.applyWhiteBalance() }
                            }
                        }
                    }
                    if camera.focusSupported {
                        Section(header: Text("对焦")) {
                            Slider(value: Binding(get: { camera.focus }, set: { camera.applyFocus($0) }), in: 0...1)
                            Button("恢复自动对焦") { camera.autoFocus() }
                        }
                    }
                
                        }.padding(12)
                    }.frame(maxWidth: 320, maxHeight: compact ? 120 : 220).modifier(SoftCameraEdges()).modifier(PaletteSurface())
                    
    }
}

private struct FinneraFramingOverlay: View {
    let ratio: CGFloat
    let style: CameraBody
    private var panoramic: Bool { abs(ratio - 24.0 / 65) < 0.000001 }
    private var caption: String { panoramic ? "XPan  65:24" : style.rawValue + "  /  " + NSLocalizedString(style.title, comment: "") }
    private var footer: String {
        switch style {
        case .analog: return "135  •  FILM"
        case .digital, .midnight: return "CCD"
        case .portrait: return "SOFT  •  PORTRAIT"
        case .modern: return ""
        }
    }
    var body: some View {
        GeometryReader { geo in
            let size = Framing.fit(geo.size, ratio: ratio)
            let width = size.width, height = size.height
            ZStack {
                Rectangle().fill(Color.black.opacity(0.72))
                    .overlay(Rectangle().frame(width: width, height: height).blendMode(.destinationOut))
                    .compositingGroup()
                Rectangle().strokeBorder(style.accent.opacity(0.65), lineWidth: 1)
                    .frame(width: width, height: height)
                VStack {
                    Text(caption).font(Font.caption.monospaced()).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    if !panoramic && !footer.isEmpty { Text(footer).font(Font.caption2.monospaced()) }
                }.padding(12).frame(width: width, height: height)
            }.frame(width: geo.size.width, height: geo.size.height).foregroundColor(style.accent)
        }.allowsHitTesting(false).transition(.opacity)
    }
}

private struct FinneraRecordingBadge: View {
    let start: Date
    let elapsed: Int?
    var body: some View {
        VStack {
            TimelineView(.periodic(from: start, by: 1)) { context in
                let seconds = elapsed ?? max(0, Int(context.date.timeIntervalSince(start)))
                let label = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                Text(label).font(Font.body.monospaced().weight(.semibold))
                    .padding(8).background(Color.red, in: Capsule())
            }
            Spacer()
        }.padding(.top, 64).allowsHitTesting(false)
    }
}

/* Third-party notice: https://github.com/lushm0nstera/XYSlider
MIT License

Copyright (c) 2025 Andrew Janson

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/
