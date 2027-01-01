import AVKit
import PhotosUI
import SwiftUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct MediaLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var assets: [PHAsset] = []
    @State private var manager = PHCachingImageManager()
    @State private var open: AssetSelection?
    @State private var filter = 0
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var confirm = false
    @State private var message = ""
    @State private var loading = true
    @State private var generation = UUID()
    private struct AssetSelection: Identifiable {
        let asset: PHAsset
        var id: String { asset.localIdentifier }
    }
    private func refresh() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { loading = false; return }
        let id = UUID(), category = filter
        generation = id
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            switch category {
            case 1: options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            case 2: options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
            case 3: options.predicate = NSPredicate(format: "favorite == YES")
            default: break
            }
            let result = PHAsset.fetchAssets(with: options)
            var items: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in
                if asset.mediaType == .image || asset.mediaType == .video { items.append(asset) }
            }
            let snapshot = items
            DispatchQueue.main.async {
                guard generation == id else { return }
                assets = snapshot
                selected.formIntersection(snapshot.map(\.localIdentifier))
                loading = false
            }
        }
    }
    private func deleteSelection() {
        let targets = assets.filter { selected.contains($0.localIdentifier) }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(targets as NSArray)
        } completionHandler: { ok, error in
            DispatchQueue.main.async {
                message = ok ? "可在系统照片的“最近删除”中恢复" : error?.localizedDescription ?? "删除失败"
                selecting = false; selected.removeAll(); refresh()
            }
        }
    }
    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    Button {
                        let id = asset.localIdentifier
                        if !selecting { open = AssetSelection(asset: asset) }
                        else if !selected.insert(id).inserted { selected.remove(id) }
                    } label: {
                        AssetThumbnail(asset: asset, manager: manager)
                            .overlay(alignment: .topTrailing) {
                                if selected.contains(asset.localIdentifier) {
                                    Image(systemName: "checkmark.circle.fill").foregroundColor(.yellow).padding(6)
                                }
                            }
                    }.buttonStyle(.plain)
                }
            }
        }.modifier(SoftCameraEdges())
    }
    var body: some View {
        NavigationView {
            VStack {
                if status == .authorized || status == .limited {
                    Picker("分类", selection: $filter) {
                        Text("全部").tag(0); Text("照片").tag(1); Text("录像").tag(2); Text("收藏").tag(3)
                    }.pickerStyle(.segmented).padding(.horizontal)
                    if status == .limited { Text("仅显示已授权的内容").font(.caption) }
                    if loading { ProgressView() }
                    else if assets.isEmpty { Text("此分类暂无内容") }
                    else { grid }
                    if selecting {
                        Button("删除所选项目（\(selected.count)）", role: .destructive) { confirm = true }.disabled(selected.isEmpty)
                    }
                } else if status == .notDetermined { ProgressView() }
                else {
                    Text("需要照片访问权限才能浏览和管理系统照片。")
                    Button("打开设置") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                }
                if !message.isEmpty { Text(message).font(.caption) }
            }
            .navigationTitle("相册").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "取消" : "选择") { selecting.toggle(); selected.removeAll() }.disabled(assets.isEmpty)
                }
            }
            .confirmationDialog("从系统照片和已同步设备删除？", isPresented: $confirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) { deleteSelection() }
            }
        }.navigationViewStyle(.stack)
        .onAppear {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in DispatchQueue.main.async { refresh() } }
        }
        .onChange(of: phase) { if $0 == .active { refresh() } }
        .onChange(of: filter) { _ in selected.removeAll(); refresh() }
        .onDisappear { manager.stopCachingImagesForAllAssets() }
        .sheet(item: $open, onDismiss: refresh) { item in AssetDetail(asset: item.asset, manager: manager) }
    }
}

private struct AssetThumbnail: View {
    let asset: PHAsset
    let manager: PHCachingImageManager
    @State private var image: UIImage?
    @State private var request = PHInvalidImageRequestID
    var body: some View {
        Color.secondary.opacity(0.15).aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                    } else { Image(systemName: "icloud").frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack {
                    if asset.isFavorite { Image(systemName: "heart.fill") }
                    if asset.mediaType == .video { Image(systemName: "video.fill"); Text(String(format: "%d:%02d", Int(asset.duration) / 60, Int(asset.duration) % 60)) }
                }.font(.caption).foregroundColor(.white).padding(4)
            }
            .accessibilityLabel(asset.mediaType == .video ? "录像" : "照片")
            .onAppear {
                request = manager.requestImage(for: asset, targetSize: CGSize(width: 360, height: 360),
                    contentMode: .aspectFill, options: nil) { result, _ in image = result }
            }
            .onDisappear { manager.cancelImageRequest(request); image = nil }
    }
}

private struct AssetDetail: View {
    let asset: PHAsset
    let manager: PHCachingImageManager
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var live: PHLivePhoto?
    @State private var player: AVPlayer?
    @State private var url: URL?
    @State private var sharing = false
    @State private var error = ""
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var request = PHInvalidImageRequestID
    @State private var favorite = false
    private func load() {
        favorite = asset.isFavorite
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            request = manager.requestAVAsset(forVideo: asset, options: options) { movie, mix, _ in
                DispatchQueue.main.async {
                    guard let movie else { error = "无法读取录像"; return }
                    let item = AVPlayerItem(asset: movie)
                    item.audioMix = mix
                    player = AVPlayer(playerItem: item)
                    url = (movie as? AVURLAsset)?.url
                }
            }
        } else if asset.mediaSubtypes.contains(.photoLive) {
            let options = PHLivePhotoRequestOptions()
            options.isNetworkAccessAllowed = true
            request = manager.requestLivePhoto(for: asset, targetSize: CGSize(width: 1920, height: 1920),
                contentMode: .aspectFit, options: options) { photo, info in
                if let photo { live = photo }
                else if info?[PHImageResultIsDegradedKey] as? Bool != true { error = "无法读取实况照片" }
            }
        } else {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            request = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                image = data.flatMap { UIImage(data: $0) }
                if image == nil { error = "无法读取照片" }
            }
        }
    }
    private func toggleFavorite() {
        let value = !favorite
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).isFavorite = value
        } completionHandler: { success, reason in
            DispatchQueue.main.async {
                if success { favorite = value } else { error = reason?.localizedDescription ?? "收藏失败" }
            }
        }
    }
    var body: some View {
        VStack {
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                Button { toggleFavorite() } label: { Image(systemName: favorite ? "heart.fill" : "heart") }.accessibilityLabel("收藏")
                if image != nil || url != nil { Button("分享") { sharing = true } }
            }.padding()
            Spacer()
            if let player { VideoPlayer(player: player) }
            else if let live { LiveView(photo: live) }
            else if let image {
                Image(uiImage: image).resizable().scaledToFit().scaleEffect(max(1, min(5, scale * pinch)))
                    .gesture(MagnificationGesture().updating($pinch) { value, state, _ in state = value }
                        .onEnded { scale = max(1, min(5, scale * $0)) })
                    .onTapGesture(count: 2) { scale = scale > 1 ? 1 : 2 }
            } else if error.isEmpty { ProgressView() }
            Spacer()
            if !error.isEmpty { Text(error) }
            if let date = asset.creationDate { Text(date.formatted()).font(.caption) }
            Text("\(asset.pixelWidth) × \(asset.pixelHeight)").font(.caption.monospacedDigit())
        }
        .onAppear { load() }
        .onDisappear { manager.cancelImageRequest(request); player?.pause() }
        .sheet(isPresented: $sharing) {
            if let image { ShareSheet(items: [image]) }
            else if let url { ShareSheet(items: [url]) }
        }
    }
}

private struct LiveView: UIViewRepresentable {
    let photo: PHLivePhoto
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = photo
        view.startPlayback(with: .hint)
        return view
    }
    func updateUIView(_ view: PHLivePhotoView, context: Context) {}
}

struct PhotoOrigin: ViewModifier {
    let space: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *), !reduced { content.matchedTransitionSource(id: "shot", in: space) }
        else { content }
    }
}
struct PhotoDestination: ViewModifier {
    let space: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *), !reduced { content.navigationTransition(.zoom(sourceID: "shot", in: space)) }
        else { content }
    }
}

struct MovieDraftView: View {
    @ObservedObject var camera: Camera
    let url: URL
    @State private var player: AVPlayer?
    @State private var confirm = false
    @State private var sharing = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack {
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                Button("分享") { player?.pause(); sharing = true }
                Menu("保存") {
                    Button("保留在 App 内") { player?.pause(); camera.saveMovie(localOnly: true) }
                    Button("存入相册") { player?.pause(); camera.saveMovie() }
                }.disabled(camera.busy)
            }
            if let player { VideoPlayer(player: player) }
            if !camera.message.isEmpty { Text(camera.message).font(.caption) }
            Button("放弃录像草稿", role: .destructive) { confirm = true }.disabled(camera.busy)
        }.padding()
        .onAppear { player = AVPlayer(url: url) }
        .onDisappear { player?.pause() }
        .onChange(of: camera.pendingMovie) { _, next in if next != url { dismiss() } }
        .sheet(isPresented: $sharing) { ShareSheet(items: [url]) }
        .confirmationDialog("永久删除这段未保存的录像？", isPresented: $confirm, titleVisibility: .visible) {
            Button("删除草稿", role: .destructive) { player?.pause(); camera.discardMovie() }
        }
    }
}
