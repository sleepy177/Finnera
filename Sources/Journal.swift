import SwiftUI
import UIKit
import PencilKit
import PhotosUI
import Photos
import CoreLocation

struct JournalCanvas: UIViewRepresentable {
    let canvas: PKCanvasView
    func makeUIView(context: Context) -> PKCanvasView {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        return canvas
    }
    func updateUIView(_ uiView: PKCanvasView, context: Context) {}
}

struct JournalEditor: View {
    let photo: UIImage
    let captureDate: Date
    let captureLocation: CLLocation?
    var startsBlank = false
    var appPhoto: UIImage? = nil
    @State private var blankPrimary = false
    @State private var pickingApp = false
    var resumeDraft = false
    var existingURL: URL? = nil
    @State private var newID = UUID()
    @State private var originalBytes: Data?
    @State private var extraBytes: [Data] = []
    @State private var replaceExtras = false
    @State private var invalidDraft = false
    @Environment(\.scenePhase) private var phase
    @State private var restoredDraft = false
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()
    @State private var note = ""
    @State private var pen = 0
    @State private var fontIndex = 0
    @State private var angle = 0.0
    @State private var noteScale = 1.0
    @State private var position = CGPoint(x:0.5,y:0.8)
    @State private var frameStyle = 0
    @State private var extras: [UIImage] = []
    @State private var picking = false
    @State private var sticker = ""
    @State private var layout = 0
    @State private var editingText = false
    @State private var editingPhoto = false
    @State private var selectedPhoto = 0
    @State private var transforms: [Int: JournalPhotoTransform] = [:]
    @State private var canvasRatio: CGFloat? = nil
    @State private var locked = true
    private var currentTransform: Binding<JournalPhotoTransform> {
        Binding(get: { transforms[selectedPhoto] ?? .init() }, set: { transforms[selectedPhoto] = $0 })
    }
    private var fontName: String { ["HelveticaNeue", "Noteworthy-Bold", "ChalkboardSE-Regular", "BradleyHandITCTT-Bold"][fontIndex] }
    private var draftURL: URL {
        existingURL ?? JournalRecord.folder.appendingPathComponent(newID.uuidString).appendingPathExtension("plist")
    }
    @State private var ink: Color = .white
    @State private var paper = false
    @State private var width: CGFloat = 4
    @State private var board: CGSize = .zero
    @State private var status = ""
    @State private var saving = false
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("关闭") { if invalidDraft || saveDraft() { dismiss() } }.disabled(saving)
                Spacer()
                Text("影像手账").font(.headline)
                Spacer()
                Button("保存") { export() }.disabled(saving || board.width <= 0)
            }.padding(.horizontal)
            GeometryReader { proxy in
                let ratio = canvasRatio ?? (blankPrimary ? 0.75 : max(0.01, photo.size.width / max(1,photo.size.height)))
                let w = min(proxy.size.width, proxy.size.height * ratio)
                let h = w / ratio
                ZStack {
                    journalBackground(size: CGSize(width:w,height:h))
                    if frameStyle != 0 { Rectangle().strokeBorder(frameStyle == 2 ? Color.black : Color.white,lineWidth:w*0.045).allowsHitTesting(false) }
                    JournalCanvas(canvas: canvas).allowsHitTesting(!editingPhoto && !editingText)
                    if !note.isEmpty || !sticker.isEmpty {
                        Text([note,sticker].filter { !$0.isEmpty }.joined(separator:"\n"))
                            .font(.custom(fontName,size:20*noteScale))
                            .foregroundColor(paper ? .black : .white)
                            .padding(8).background(paper ? Color.white.opacity(0.88) : Color.black.opacity(0.35))
                            .cornerRadius(8).rotationEffect(.degrees(angle))
                            .position(x:position.x*w,y:position.y*h)
                            .gesture(DragGesture(coordinateSpace:.named("journal")).onChanged { value in
                                position = CGPoint(x:min(0.95,max(0.05,value.location.x/w)),y:min(0.95,max(0.05,value.location.y/h)))
                            }).allowsHitTesting(editingText)
                    }
                }.frame(width:w,height:h).clipped().coordinateSpace(name:"journal")
                 .frame(maxWidth:.infinity,maxHeight:.infinity)
                 .onAppear { resizeBoard(CGSize(width:w,height:h)); if !restoredDraft && startsBlank { blankPrimary = true; paper = true; ink = .black; restoredDraft = true }; updateInk(); if resumeDraft && !restoredDraft { restoredDraft = true; loadDraft() } }
                 .onChange(of: CGSize(width: w, height: h)) { _, size in resizeBoard(size) }
            }
            TextField("添加一段笔记", text: $note).textFieldStyle(.roundedBorder).padding(.horizontal)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    Menu("画笔") { ForEach(0..<3) { i in Button(["钢笔","铅笔","荧光笔"][i]) { pen = i; updateInk() } } }
                    Menu("字体") { ForEach(0..<4) { i in Button(["标准","手写","粉笔","随笔"][i]) { fontIndex = i } } }
                    Button(editingText ? "绘画" : "移动文字") { editingText.toggle(); editingPhoto = false }
                    Button(editingPhoto ? "完成照片编辑" : "调整照片") { editingPhoto.toggle(); editingText = false }
                    Menu("画布比例") {
                        Button("原始") { canvasRatio = nil }
                        Button("1:1") { canvasRatio = 1 }
                        Button("3:4") { canvasRatio = 0.75 }
                        Button("9:16") { canvasRatio = 9.0/16 }
                        Button("16:9") { canvasRatio = 16.0/9 }
                    }
                    Menu("装饰") { ForEach(["","♡","✦","✿","— 记忆 —",DateFormatter.localizedString(from:Date(),dateStyle:.medium,timeStyle:.none)],id:\.self) { item in Button(item.isEmpty ? "无" : item) { sticker = item } } }
                    Menu("相纸") { ForEach(0..<3) { i in Button(["无","白边","黑边"][i]) { frameStyle = i } } }
                    Menu("导入照片") {
                        Button("系统相册") { replaceExtras = false; picking = true }
                        Button("App 内照片") { pickingApp = true }
                    }.disabled(extras.count >= 3)
                    if !extras.isEmpty {
                        Button("替换附图") { replaceExtras = true; picking = true }
                        Button("移除附图", role: .destructive) {
                            let index = blankPrimary ? min(selectedPhoto, extras.count - 1) : selectedPhoto == 0 ? extras.count - 1 : selectedPhoto - 1
                            extras.remove(at: index)
                            if extraBytes.indices.contains(index) { extraBytes.remove(at: index) }
                            let removed = index + (blankPrimary ? 0 : 1)
                            var updated: [Int: JournalPhotoTransform] = [:]
                            for (key, transform) in transforms where key != removed {
                                updated[key > removed ? key - 1 : key] = transform
                            }
                            transforms = updated
                            selectedPhoto = 0
                        }
                    }
                    Button("布局") { layout = (layout+1)%2 }
                    Button("存草稿") { saveDraft() }
                    Button("读草稿") { loadDraft() }.disabled(!FileManager.default.fileExists(atPath: draftURL.path))
                }.padding(.horizontal)
            }
            if editingPhoto && (!blankPrimary || !extras.isEmpty) { JournalTransformControls(value: currentTransform, locked: $locked, selected: $selectedPhoto, count: extras.count + (blankPrimary ? 0 : 1)) }
            if editingText {
                HStack { Text("旋转"); Slider(value:$angle,in:-180...180); Text("大小"); Slider(value:$noteScale,in:0.5...2) }.padding(.horizontal)
            }
            HStack {
                ColorPicker("画笔", selection: $ink, supportsOpacity: false).labelsHidden()
                Slider(value: $width, in: 1...16).accessibilityLabel("笔宽")
                Button { canvas.tool = PKEraserTool(.vector) } label: { Image(systemName:"eraser") }
                Button { updateInk() } label: { Image(systemName:"pencil.tip") }
                Button { canvas.undoManager?.undo() } label: { Image(systemName:"arrow.uturn.backward") }
                Button { canvas.undoManager?.redo() } label: { Image(systemName:"arrow.uturn.forward") }
                Button { paper.toggle() } label: { Image(systemName:"note.text") }
            }.padding().modifier(PaletteSurface())
            if !status.isEmpty { Text(status).font(.caption) }
        }.padding(.vertical)
         .onChange(of: ink) { _ in updateInk() }
         .onChange(of: width) { _ in updateInk() }
         .interactiveDismissDisabled()
         .onChange(of: phase) { if $0 == .inactive && !invalidDraft { saveDraft() } }
         .sheet(isPresented: $pickingApp) {
            JournalAppPhotoPicker(recent: appPhoto, limit: max(0, 3 - extras.count)) { images in
                extras.append(contentsOf: images.prefix(max(0, 3 - extras.count)))
                selectedPhoto = 0
                pickingApp = false
            }
         }
         .sheet(isPresented: $picking) {
            JournalPicker(limit: replaceExtras ? 3 : 3 - extras.count) { images in
                if !images.isEmpty {
                    if replaceExtras {
                        extras.removeAll(); extraBytes.removeAll()
                        transforms = blankPrimary ? [:] : transforms.filter { $0.key == 0 }
                    }
                    extras.append(contentsOf: images.prefix(3 - extras.count))
                    selectedPhoto = 0
                }
                picking = false
            }
         }
    }
    private func resizeBoard(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != board else { return }
        if board.width > 0, board.height > 0, !canvas.drawing.strokes.isEmpty {
            let change = CGAffineTransform(scaleX: size.width / board.width, y: size.height / board.height)
            canvas.drawing = canvas.drawing.transformed(using: change)
        }
        board = size
    }

    private func updateInk() { canvas.tool = PKInkingTool([PKInkingTool.InkType.pen,.pencil,.marker][pen], color: UIColor(ink), width: width) }
    private func cells(_ size: CGSize) -> [CGRect] {
        let count = extras.count + (blankPrimary ? 0 : 1)
        if count == 0 { return [] }
        if count == 1 { return [CGRect(origin:.zero,size:size)] }
        return (0..<count).map { i in
            if layout == 0 { return CGRect(x:0,y:CGFloat(i)*size.height/CGFloat(count),width:size.width,height:size.height/CGFloat(count)) }
            if count == 3 && i == 2 {
                return CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)
            }
            let rows = CGFloat((count+1)/2)
            return CGRect(x:CGFloat(i%2)*size.width/2,y:CGFloat(i/2)*size.height/rows,width:size.width/2,height:size.height/rows)
        }
    }
    private func journalBackground(size:CGSize) -> some View {
        ZStack(alignment:.topLeading) {
            (paper ? Color.white : Color.black)
            ForEach(Array(cells(size).enumerated()),id:\.offset) { pair in
                JournalPhotoTile(image: (blankPrimary ? extras : [photo]+extras)[pair.offset], rect: pair.element,
                    value: Binding(get: { transforms[pair.offset] ?? .init() }, set: { transforms[pair.offset] = $0 }),
                    active: editingPhoto && selectedPhoto == pair.offset, locked: locked)
                    .onTapGesture { if editingPhoto { selectedPhoto = pair.offset } }
                    .position(x:pair.element.midX,y:pair.element.midY)
            }
        }.frame(width:size.width,height:size.height)
    }
    @discardableResult private func saveDraft() -> Bool {
        guard !invalidDraft, board.width > 0, board.height > 0 else { return false }
        do {
            guard let primary = originalBytes ?? photo.jpegData(compressionQuality: 0.95) else {
                status = "无法编码封面"; return false
            }
            originalBytes = primary
            while extraBytes.count < extras.count {
                guard let data = extras[extraBytes.count].jpegData(compressionQuality: 0.95) else {
                    status = "无法编码附图"; return false
                }
                extraBytes.append(data)
            }
            let data: [String:Any] = ["transforms": try JSONEncoder().encode(transforms), "ratio": Double(canvasRatio ?? 0), "drawing":canvas.drawing.dataRepresentation(),"note":note,"sticker":sticker,"x":Double(position.x),"y":Double(position.y),"angle":angle,"scale":noteScale,"font":fontIndex,"frame":frameStyle,"layout":layout,"paper":paper,"w":Double(board.width),"h":Double(board.height),"photo":primary,"blankPrimary":blankPrimary,"extras":extraBytes,"date":captureDate,"location":captureLocation.map{[$0.coordinate.latitude,$0.coordinate.longitude]} ?? []]
            try FileManager.default.createDirectory(at:draftURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try PropertyListSerialization.data(fromPropertyList:data,format:.binary,options:0).write(to:draftURL,options:.atomic)
            status = "草稿已保存"
            return true
        } catch { status = error.localizedDescription; return false }
    }
    private func loadDraft() {
        do {
            let data = try Data(contentsOf:draftURL)
            guard let d = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) as? [String:Any],
                  let original = d["photo"] as? Data, (resumeDraft || original == originalBytes),
                  let drawing = d["drawing"] as? Data else { invalidDraft = true; status = "草稿与当前照片不匹配"; return }
            let oldW = d["w"] as? Double ?? 0, oldH = d["h"] as? Double ?? 0
            let restored = try PKDrawing(data:drawing)
            canvas.drawing = oldW > 0 && oldH > 0 && board.width > 0 ? restored.transformed(using:CGAffineTransform(scaleX:board.width/CGFloat(oldW),y:board.height/CGFloat(oldH))) : restored
            note = d["note"] as? String ?? ""; sticker = d["sticker"] as? String ?? ""
            position = CGPoint(x:d["x"] as? Double ?? 0.5,y:d["y"] as? Double ?? 0.8)
            angle = d["angle"] as? Double ?? 0; noteScale = d["scale"] as? Double ?? 1
            fontIndex = min(3,max(0,d["font"] as? Int ?? 0)); frameStyle = d["frame"] as? Int ?? 0
            layout = d["layout"] as? Int ?? 0; paper = d["paper"] as? Bool ?? false
            originalBytes = original
            blankPrimary = d["blankPrimary"] as? Bool ?? false
            extraBytes = Array((d["extras"] as? [Data] ?? []).prefix(3))
            extras = extraBytes.compactMap { UIImage(data: $0) }
            guard extras.count == extraBytes.count else { invalidDraft = true; status = "附图损坏，已保护原稿"; return }
            transforms = try (d["transforms"] as? Data).map { try JSONDecoder().decode([Int: JournalPhotoTransform].self, from: $0) } ?? [:]
            transforms = transforms.filter { $0.key >= 0 && $0.key < extras.count + (blankPrimary ? 0 : 1) }.mapValues { $0.normalized }
            let ratio = d["ratio"] as? Double ?? 0
            canvasRatio = ratio.isFinite && ratio >= 0.25 && ratio <= 4 ? CGFloat(ratio) : nil
            selectedPhoto = 0
            invalidDraft = false
            status = "草稿已恢复"
        } catch { invalidDraft = true; status = error.localizedDescription }
    }
    private func export() {
        guard board.width > 0, board.height > 0, !saving else { return }
        saving = true
        let pixelWidth = blankPrimary ? max(2048, extras.map { $0.size.width * $0.scale }.max() ?? 0) : photo.size.width * photo.scale
        let pixelHeight = pixelWidth / (board.width / board.height)
        let limit = min(1, 8192 / max(pixelWidth, pixelHeight))
        let size = CGSize(width: pixelWidth * limit, height: pixelHeight * limit)
        let scale = size.width / board.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawing = canvas.drawing.image(from: CGRect(origin:.zero,size:board),scale:scale)
        let result = UIGraphicsImageRenderer(size:size,format:format).image { ctx in
            (paper ? UIColor.white : UIColor.black).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for (index, pair) in zip(blankPrimary ? extras : [photo]+extras,cells(size)).enumerated() {
                let (image, rect) = pair
                let transform = (transforms[index] ?? .init()).normalized
                ctx.cgContext.saveGState(); ctx.cgContext.clip(to:rect)
                let factor = max(rect.width/image.size.width,rect.height/image.size.height)
                let w = image.size.width*factor*transform.xScale, h = image.size.height*factor*transform.yScale
                ctx.cgContext.translateBy(x: rect.midX + transform.x * rect.width, y: rect.midY + transform.y * rect.height)
                ctx.cgContext.rotate(by: transform.angle * .pi / 180)
                image.draw(in:CGRect(x:-w/2,y:-h/2,width:w,height:h))
                ctx.cgContext.restoreGState()
            }
            if frameStyle != 0 {
                (frameStyle == 2 ? UIColor.black : UIColor.white).setStroke()
                let border = UIBezierPath(rect:CGRect(origin:.zero,size:size).insetBy(dx:size.width*0.0225,dy:size.width*0.0225))
                border.lineWidth = size.width*0.045; border.stroke()
            }
            drawing.draw(in:CGRect(origin:.zero,size:size))
            if !note.isEmpty || !sticker.isEmpty {
                let font = UIFont(name:fontName,size:20*scale*noteScale) ?? UIFont.systemFont(ofSize:20*scale*noteScale)
                let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
                let attributes: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:paper ? UIColor.black : UIColor.white,.paragraphStyle:paragraph]
                let text = NSAttributedString(string:[note,sticker].filter{ !$0.isEmpty }.joined(separator:"\n"),attributes:attributes)
                let margin = 22*scale
                let available = max(1,size.width-2*margin)
                let measured = text.boundingRect(with:CGSize(width:available,height:size.height),options:[.usesLineFragmentOrigin,.usesFontLeading],context:nil)
                let textWidth = min(available,ceil(measured.width))
                let rect = CGRect(x:-textWidth/2,y:-measured.height/2,width:textWidth,height:measured.height)
                ctx.cgContext.saveGState()
                ctx.cgContext.translateBy(x:position.x*size.width,y:position.y*size.height)
                ctx.cgContext.rotate(by:CGFloat(angle * .pi / 180))
                (paper ? UIColor.white.withAlphaComponent(0.88) : UIColor.black.withAlphaComponent(0.35)).setFill()
                UIBezierPath(roundedRect:rect.insetBy(dx:-8*scale,dy:-8*scale),cornerRadius:12*scale).fill()
                text.draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading],context:nil)
                ctx.cgContext.restoreGState()
            }
        }
        PHPhotoLibrary.requestAuthorization(for:.addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async { saving = false; status = "未获得相册保存权限" }; return
            }
            PHPhotoLibrary.shared().performChanges({ let request = PHAssetChangeRequest.creationRequestForAsset(from:result); request.creationDate = captureDate; request.location = captureLocation }) { ok,error in
                DispatchQueue.main.async { saving = false; status = ok ? "手账已保存，原照片保留" : (error?.localizedDescription ?? "保存失败") }
            }
        }
    }
}

struct JournalPicker: UIViewControllerRepresentable {
    var limit = 100
    let completion: ([UIImage])->Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context:Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(); config.filter = .images; config.selectionLimit = max(1, limit); config.selection = .ordered
        let picker = PHPickerViewController(configuration:config); picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ uiViewController:PHPickerViewController,context:Context) {}
    final class Coordinator:NSObject,PHPickerViewControllerDelegate {
        let completion:([UIImage])->Void
        init(_ completion:@escaping ([UIImage])->Void) { self.completion = completion }
        func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
            let group = DispatchGroup()
            var images:[Int:UIImage] = [:]
            for (index,result) in results.enumerated() where result.itemProvider.canLoadObject(ofClass:UIImage.self) {
                group.enter()
                result.itemProvider.loadObject(ofClass:UIImage.self) { object,_ in
                    DispatchQueue.main.async { if let image = object as? UIImage { images[index] = image }; group.leave() }
                }
            }
            group.notify(queue:.main) { self.completion(images.keys.sorted().compactMap{images[$0]}) }
        }
    }
}


private struct JournalRecord: Identifiable {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let folder = root.appendingPathComponent("Journals", isDirectory: true)
    let id: URL
    let date: Date
    let note: String
    let cover: UIImage
    let location: CLLocation?

    static func read(_ url: URL, thumbnail: Bool) -> JournalRecord? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let bytes = dict["photo"] as? Data else { return nil }
        let image: UIImage?
        if thumbnail { image = PrintFrame.thumbnail(bytes, limit: 172).map { UIImage(cgImage: $0) } }
        else { image = UIImage(data: bytes) }
        guard let image else { return nil }
        let coordinates = dict["location"] as? [Double] ?? []
        let location = coordinates.count == 2 ? CLLocation(latitude: coordinates[0], longitude: coordinates[1]) : nil
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return JournalRecord(id: url, date: dict["date"] as? Date ?? modified ?? Date(),
                             note: dict["note"] as? String ?? "", cover: image, location: location)
    }
}

struct JournalLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var entry: JournalRecord?
    @State private var records: [JournalRecord] = []
    @State private var query = ""
    @State private var useDay = false
    @State private var day = Date()
    @State private var message = ""
    @State private var newPhoto: UIImage?
    private var visible: [JournalRecord] {
        records.filter { record in
            (!useDay || Calendar.current.isDate(record.date, inSameDayAs: day)) &&
            (query.isEmpty || record.note.localizedCaseInsensitiveContains(query))
        }
    }
    private func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            var files = (try? FileManager.default.contentsOfDirectory(at: JournalRecord.folder, includingPropertiesForKeys: nil)) ?? []
            let legacy = JournalRecord.root.appendingPathComponent("JournalDraft.plist")
            if FileManager.default.fileExists(atPath: legacy.path) { files.append(legacy) }
            let drafts = files.filter { $0.pathExtension == "plist" }
            let result = drafts.compactMap { url in autoreleasepool { JournalRecord.read(url, thumbnail: true) } }
                .sorted { $0.date > $1.date }
            DispatchQueue.main.async {
                records = result
                message = result.count < drafts.count ? "部分手账无法读取，已保留原稿" : ""
            }
        }
    }
    private func select(_ record: JournalRecord) {
        DispatchQueue.global(qos: .userInitiated).async {
            let full = JournalRecord.read(record.id, thumbnail: false)
            DispatchQueue.main.async {
                if let full { entry = full } else { message = "无法读取手账" }
            }
        }
    }
    private var entries: some View {
        List {
            Button { picking = true } label: { Label("从相册新建手账", systemImage: "photo.on.rectangle") }
            Toggle("按日期查看", isOn: $useDay)
            if useDay { DatePicker("日期", selection: $day, displayedComponents: .date).datePickerStyle(.graphical) }
            if visible.isEmpty { Text("暂无符合条件的手账").foregroundColor(.secondary) }
            ForEach(visible) { record in
                Button { select(record) } label: {
                    HStack {
                        Image(uiImage: record.cover).resizable().scaledToFill().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading) {
                            Text(record.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                            Text(record.note.isEmpty ? "无标题" : record.note).lineLimit(2).foregroundColor(.secondary)
                        }
                    }
                }
            }
            if !message.isEmpty { Text(message) }
            Text("仅存储在此设备 · 未启用 iCloud 同步").font(.caption).foregroundColor(.secondary)
        }.modifier(SoftCameraEdges())
    }
    var body: some View {
        NavigationStack {
            entries.navigationTitle("影像手账").searchable(text: $query, prompt: "搜索笔记或 #标签")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .onAppear { refresh() }
        .sheet(isPresented: $picking, onDismiss: {
            if let photo = newPhoto {
                entry = JournalRecord(id: JournalRecord.folder.appendingPathComponent(UUID().uuidString + ".plist"),
                                      date: Date(), note: "", cover: photo, location: nil)
                newPhoto = nil
            }
        }) {
            JournalPicker(limit: 1) { images in newPhoto = images.first; picking = false }
        }
        .sheet(item: $entry, onDismiss: refresh) { item in
            JournalEditor(photo: item.cover, captureDate: item.date, captureLocation: item.location,
                          resumeDraft: FileManager.default.fileExists(atPath: item.id.path), existingURL: item.id)
        }
    }
}

private struct JournalPhotoTransform: Codable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var xScale: CGFloat = 1
    var yScale: CGFloat = 1
    var angle: CGFloat = 0
    var normalized: Self {
        func clamp(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat, _ fallback: CGFloat) -> CGFloat {
            v.isFinite ? min(high, max(low, v)) : fallback
        }
        return .init(x: clamp(x,-1,1,0), y: clamp(y,-1,1,0), xScale: clamp(xScale,0.25,4,1), yScale: clamp(yScale,0.25,4,1), angle: clamp(angle,-180,180,0))
    }
}
private struct JournalPhotoTile: View {
    let image: UIImage
    let rect: CGRect
    @Binding var value: JournalPhotoTransform
    let active: Bool
    let locked: Bool
    @GestureState private var drag: CGSize = .zero
    @GestureState private var zoom: CGFloat = 1
    @GestureState private var rotation: Angle = .zero
    var body: some View {
        let t = value.normalized
        let factor = max(rect.width / max(1,image.size.width), rect.height / max(1,image.size.height))
        let w = image.size.width * factor * t.xScale * zoom
        let h = image.size.height * factor * t.yScale * zoom
        Image(uiImage: image).resizable().frame(width: w, height: h)
            .rotationEffect(.degrees(Double(t.angle)) + rotation)
            .offset(x: t.x * rect.width + drag.width, y: t.y * rect.height + drag.height)
            .frame(width: rect.width, height: rect.height).clipped()
            .contentShape(Rectangle())
            .overlay(Rectangle().strokeBorder(active ? Color.yellow : Color.clear, lineWidth: 2).allowsHitTesting(false))
            .gesture(DragGesture().updating($drag) { v,s,_ in s = v.translation }.onEnded { v in
                value.x += v.translation.width / max(1,rect.width); value.y += v.translation.height / max(1,rect.height); value = value.normalized
            }, including: active ? .all : .none)
            .simultaneousGesture(MagnificationGesture().updating($zoom) { v,s,_ in s = v }.onEnded { v in
                value.xScale *= v; value.yScale *= v; value = value.normalized
            }, including: active ? .all : .none)
            .simultaneousGesture(RotationGesture().updating($rotation) { v,s,_ in s = v }.onEnded { v in
                value.angle += CGFloat(v.degrees); value = value.normalized
            }, including: active ? .all : .none)
    }
}
private struct JournalTransformControls: View {
    @Binding var value: JournalPhotoTransform
    @Binding var locked: Bool
    @Binding var selected: Int
    let count: Int
    var body: some View {
        VStack {
            HStack {
                Picker("照片", selection: $selected) { ForEach(0..<count, id: \.self) { Text("照片 \($0+1)").tag($0) } }
                Toggle("锁定比例", isOn: $locked).fixedSize()
                Button("重置") { value = .init() }
            }
            HStack {
                Text("宽度")
                Slider(value: Binding(get: { value.xScale }, set: { v in
                    let factor = v / max(0.25,value.xScale)
                    value.xScale = v
                    if locked { value.yScale *= factor }
                    value = value.normalized
                }), in: 0.25...4)
                if !locked { Text("高度"); Slider(value: $value.yScale, in: 0.25...4) }
            }
            HStack { Text("旋转"); Slider(value: $value.angle, in: -180...180) }
        }.padding(.horizontal)
    }
}


// Full-resolution local archive of successfully saved Finnera captures.
enum JournalCaptureArchive {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JournalCaptureArchive", isDirectory: true)
    }
    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension == "jpg" }.sorted {
            ($0.resourceValuesSafeDate) > ($1.resourceValuesSafeDate)
        }
    }
}
private extension URL {
    var resourceValuesSafeDate: Date { (try? resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
}
struct JournalAppPhotoPicker: View {
    let recent: UIImage?
    let limit: Int
    let completion: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var selected: [URL] = []
    @State private var useRecent = false
    @State private var loading = false
    @State private var error = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 4)], spacing: 4) {
                    if let recent {
                        tile(recent, chosen: useRecent) {
                            if useRecent { useRecent = false }
                            else if selected.count < limit { useRecent = true }
                        }
                    }
                    ForEach(files, id: \.self) { url in
                        JournalArchiveTile(url: url, chosen: selected.contains(url)) {
                            if let index = selected.firstIndex(of: url) { selected.remove(at: index) }
                            else if selected.count + (useRecent ? 1 : 0) < limit { selected.append(url) }
                        }
                    }
                }.padding(8)
                if files.isEmpty && recent == nil { Text("暂无 App 内照片").foregroundStyle(.secondary).padding() }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("App 内照片")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(loading) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入 (\(selected.count + (useRecent ? 1 : 0)))") {
                        loading = true
                        let urls = selected
                        let first = useRecent ? recent : nil
                        DispatchQueue.global(qos: .userInitiated).async {
                            let images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
                            DispatchQueue.main.async {
                                loading = false
                                guard images.count == urls.count else { error = "部分照片无法读取，请重新选择"; return }
                                completion((first.map { [$0] } ?? []) + images)
                            }
                        }
                    }.disabled(loading || (selected.isEmpty && !useRecent))
                }
            }
            .modifier(SoftCameraEdges())
            .task {
                let recentFiles = (try? await MediaStore.shared.index().items) ?? []
                let stored = recentFiles.filter { $0.kind != .video && !$0.pending }
                files = stored.map { MediaStore.shared.file($0, $0.current) } +
                    (await Task.detached { JournalCaptureArchive.files() }.value)
            }
        }.interactiveDismissDisabled(loading)
    }
    private func tile(_ image: UIImage, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(uiImage: image).resizable().scaledToFill().frame(height: 100).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topTrailing) { Image(systemName: chosen ? "checkmark.circle.fill" : "circle").padding(6).foregroundStyle(.white) }
        }.buttonStyle(.plain)
    }
}
private struct JournalArchiveTile: View {
    let url: URL
    let chosen: Bool
    let action: () -> Void
    @State private var thumbnail: CGImage?
    var body: some View {
        Button(action: action) {
            ZStack {
                Color.gray.opacity(0.15)
                if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().scaledToFill() }
            }.frame(height: 100).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topTrailing) { Image(systemName: chosen ? "checkmark.circle.fill" : "circle").padding(6).foregroundStyle(.white) }
        }.buttonStyle(.plain)
            .task {
                thumbnail = await Task.detached(priority: .utility) {
                    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil as CGImage? }
                    return PrintFrame.thumbnail(data, limit: 240)
                }.value
            }
    }
}


struct FreeJournalBoard: View {
    var recent: UIImage?
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FreeJournalItem] = []
    @State private var selected: UUID?
    @State private var pan = CGSize.zero
    @State private var zoom: CGFloat = 1
    @GestureState private var panDelta = CGSize.zero
    @GestureState private var pinch: MagnifyGesture.Value? = nil
    @State private var undo: [FreeJournalSnapshot] = []
    @State private var redo: [FreeJournalSnapshot] = []
    @State private var appPicker = false
    @State private var systemPicker = false
    @State private var textEditor = false
    @State private var draftText = ""
    @State private var status = ""
    @State private var dragStart: [FreeJournalItem]?
    @State private var boardID = UUID()
    @State private var history = false
    @State private var draftSearch = ""
    @State private var boardName = "未命名手帐"
    @State private var renameBoard = false
    @State private var editingID: UUID?
    @State private var pendingName = ""
    @State private var store = JournalBoardStore()
    @State private var exporting = false
    @State private var indexing = false
    @State private var pendingDelete: URL?
    @State private var confirmDelete = false
    @State private var drafts: [BoardSummary] = []
    @State private var drawingMode = false
    @State private var lastInk = Data()
    @State private var applyingHistory = false
    @State private var multiSelect = false
    @State private var selection: Set<UUID> = []
    @State private var inkCanvas = PKCanvasView()
    @State private var inkData = Data()
    @State private var inkColor = Color.primary
    @State private var inkWidth: CGFloat = 4
    @State private var erasing = false
    @State private var penKind = 0
    @State private var saveTask: Task<Void, Never>?
    @State private var cropEditor = false
    @State private var cropValue: CGFloat = 1
    @State private var cropX: CGFloat = 0
    @State private var cropY: CGFloat = 0
    @State private var importing = false
    @State private var opacityEditor = false
    @State private var opacityValue = 1.0
    @State private var guideX: CGFloat?
    @State private var guideY: CGFloat?
    @Environment(\.scenePhase) private var scenePhase
    private var scale: CGFloat { min(8, max(0.1, zoom * (pinch?.magnification ?? 1))) }
    private func anchoredPan(_ value: MagnifyGesture.Value?, in size: CGSize) -> CGSize {
        guard let value else { return pan }
        let factor = min(8, max(0.1, zoom * value.magnification)) / zoom
        let x = value.startLocation.x - size.width / 2
        let y = value.startLocation.y - size.height / 2
        return CGSize(width: x + (pan.width - x) * factor, height: y + (pan.height - y) * factor)
    }
    private var folder: URL { JournalCaptureArchive.folder.deletingLastPathComponent().appendingPathComponent("FreeJournalBoards", isDirectory: true) }
    var body: some View {
        GeometryReader { geo in
            let offset = anchoredPan(pinch, in: geo.size)
            ZStack {
                Color.black
                Canvas { context, size in
                    let spacing = max(12, 24 * scale)
                    let ox = (size.width / 2 + offset.width + panDelta.width).truncatingRemainder(dividingBy: spacing)
                    let oy = (size.height / 2 + offset.height + panDelta.height).truncatingRemainder(dividingBy: spacing)
                    for x in stride(from: ox, through: size.width, by: spacing) {
                        for y in stride(from: oy, through: size.height, by: spacing) {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.secondary.opacity(0.35)))
                        }
                    }
                }.allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { selected = nil; selection = [] }
                    .gesture(DragGesture().updating($panDelta) { value, state, _ in state = value.translation }.onEnded { value in
                        pan.width += value.translation.width; pan.height += value.translation.height
                    })
                ForEach(items.filter { item in
                    let x = geo.size.width / 2 + offset.width + panDelta.width + item.x * scale
                    let y = geo.size.height / 2 + offset.height + panDelta.height + item.y * scale
                    let radius = hypot(item.width, item.height) * scale / 2 + 100
                    return selected == item.id || (x + radius >= 0 && x - radius <= geo.size.width && y + radius >= 0 && y - radius <= geo.size.height)
                }) { item in
                    object(item)
                        .position(x: geo.size.width / 2 + offset.width + panDelta.width + item.x * scale,
                                  y: geo.size.height / 2 + offset.height + panDelta.height + item.y * scale)
                }
                if let x = guideX { Path { path in let px = geo.size.width / 2 + pan.width + x * scale; path.move(to: CGPoint(x: px, y: 0)); path.addLine(to: CGPoint(x: px, y: geo.size.height)) }.stroke(.blue, style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false) }
                if let y = guideY { Path { path in let py = geo.size.height / 2 + pan.height + y * scale; path.move(to: CGPoint(x: 0, y: py)); path.addLine(to: CGPoint(x: geo.size.width, y: py)) }.stroke(.blue, style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false) }
                FreeJournalInk(canvas: inkCanvas, data: $inkData, active: drawingMode,
                               offset: CGSize(width: geo.size.width / 2 + offset.width + panDelta.width, height: geo.size.height / 2 + offset.height + panDelta.height),
                               scale: scale, color: UIColor(inkColor), width: inkWidth, erasing: erasing, penKind: penKind,
                               navigate: { delta, factor, anchor in
                                   let old = zoom; let next = min(8, max(0.1, old * factor)); let ratio = next / old
                                   pan.width = anchor.x - geo.size.width / 2 - (anchor.x - geo.size.width / 2 - pan.width) * ratio + delta.x
                                   pan.height = anchor.y - geo.size.height / 2 - (anchor.y - geo.size.height / 2 - pan.height) * ratio + delta.y
                                   zoom = next
                               })
                    .allowsHitTesting(drawingMode)
                VStack {
                    HStack {
                        Button { if save() { dismiss() } } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }.accessibilityLabel("返回")
                        Spacer()
                        Button { if save() { draftSearch = ""; history = true } } label: {
                            Label(boardName, systemImage: "clock.arrow.circlepath").lineLimit(1).frame(minHeight: 44)
                        }.font(.headline).accessibilityHint("打开历史手帐")
                        Spacer()
                        Menu {
                            Button("保存草稿") { if save(force: true) { status = "草稿已保存" } }
                            Button("导出整张手帐到相册") { exportBoard() }.disabled(items.isEmpty && inkData.isEmpty)
                            Button("重命名") { pendingName = boardName; renameBoard = true }
                        } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                        .accessibilityLabel("保存与导出")
                    }.padding(.horizontal, 8).modifier(PaletteSurface()).disabled(importing || exporting)
                    Spacer()
                    if let id = selected, let item = items.first(where: { $0.id == id }) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                if item.photo == nil {
                                    Button("编辑文字") { editingID = id; draftText = item.text; textEditor = true }.disabled(item.locked)
                                }
                                Button("缩小") { transformGroup(id, factor: 1 / 1.15, degrees: 0) }.disabled(item.locked)
                                Button("放大") { transformGroup(id, factor: 1.15, degrees: 0) }.disabled(item.locked)
                                Button("旋转") { transformGroup(id, factor: 1, degrees: 15) }.disabled(item.locked)
                                Button("透明度") { opacityValue = item.opacity ?? 1; opacityEditor = true }.disabled(item.locked)
                                if item.photo != nil {
                                    Button("裁剪") { cropValue = item.crop ?? 1; cropX = item.cropX ?? 0; cropY = item.cropY ?? 0; cropEditor = true }.disabled(item.locked)
                                }
                                Button(item.locked ? "解锁" : "锁定") { mutate(id) { $0.locked.toggle() } }
                                Button("置顶") { checkpoint(); if let i = items.firstIndex(where: { $0.id == id }) { let value = items.remove(at: i); items.append(value) } }
                                Button("置底") { checkpoint(); if let i = items.firstIndex(where: { $0.id == id }) { let value = items.remove(at: i); items.insert(value, at: 0) } }
                                Button("复制") { checkpoint(); var copy = item; copy.id = UUID(); copy.group = nil; copy.x += 24; copy.y += 24; items.append(copy); selected = copy.id }
                                Button("删除", role: .destructive) { checkpoint(); items.removeAll { $0.id == id }; selection.remove(id); selected = nil }.disabled(item.locked)
                            }.padding(12)
                        }.modifier(PaletteSurface())
                    }
                    tools(in: geo.size)
                    if exporting { ProgressView("正在导出手帐").font(.caption) }
                    if importing { ProgressView("正在导入照片").font(.caption) }
                    if !status.isEmpty { Text(status).font(.caption) }
                }.padding(12)
            }
            .clipped()
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in
                if !drawingMode { state = value }
            }.onEnded { value in
                guard !drawingMode else { return }
                pan = anchoredPan(value, in: geo.size)
                zoom = min(8, max(0.1, zoom * value.magnification))
            })
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .sheet(isPresented: $cropEditor) { cropSheet }
        .sheet(isPresented: $opacityEditor) {
            VStack(spacing: 24) {
                Text("透明度").font(.headline)
                Slider(value: $opacityValue, in: 0...1)
                Text("\(Int(opacityValue * 100))%").monospacedDigit()
                Button("应用") { if let id = selected { mutate(id) { $0.opacity = opacityValue } }; opacityEditor = false }
            }.padding(24).presentationDetents([.height(260), .large])
        }
        .sheet(isPresented: $appPicker) { JournalAppPhotoPicker(recent: recent, limit: 100) { images in add(images); appPicker = false } }
        .sheet(isPresented: $systemPicker) { JournalPicker { images in add(images); systemPicker = false } }
        .sheet(isPresented: $textEditor) {
            NavigationStack {
                TextEditor(text: $draftText).padding().navigationTitle("文字").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { textEditor = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") {
                                if let id = editingID { mutate(id) { $0.text = draftText } }
                                else {
                                    checkpoint()
                                    let item = FreeJournalItem(text: draftText, x: -pan.width / zoom, y: -pan.height / zoom)
                                    items.append(item); selected = item.id
                                }
                                textEditor = false
                            }.disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $history, onDismiss: { drafts = [] }) { historySheet }
        .alert("重命名手帐", isPresented: $renameBoard) {
            TextField("名称", text: $pendingName)
            Button("保存") {
                let name = pendingName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                boardName = name
                if save(force: true) { status = "草稿已保存" }
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: items) { _ in scheduleSave() }
        .onChange(of: inkData) { value in
            if !applyingHistory && value != lastInk { undo.append(FreeJournalSnapshot(items: items, ink: lastInk)); if undo.count > 30 { undo.removeFirst() }; redo.removeAll() }
            applyingHistory = false; lastInk = value; scheduleSave()
        }
        .onChange(of: zoom) { _ in scheduleSave() }
        .onChange(of: pan) { _ in scheduleSave() }
        .onChange(of: scenePhase) { if $0 != .active { save() } }
    }
    private func object(_ item: FreeJournalItem) -> some View {
        ZStack {
            if let data = item.photo {
                photoPreview(item, data: data, scale: scale)
            } else {
                JournalText(item: item, scale: scale)
            }
        }.frame(width: item.width * scale, height: item.height * scale).clipped().opacity(item.opacity ?? 1)
            .contentShape(Rectangle())
            .overlay { if selected == item.id || selection.contains(item.id) { Rectangle().stroke(Color.blue, lineWidth: 2).allowsHitTesting(false) } }
            .onTapGesture { if multiSelect { if selection.contains(item.id) { selection.remove(item.id); selected = nil } else { selection.insert(item.id); selected = item.id } } else { selected = item.id; selection = [] } }
            .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                move(item, translation: value.translation)
            }.onEnded { _ in
                finishObjectGesture()
            })
            .overlay { if selected == item.id && !item.locked && !drawingMode { resizeHandles(item) } }
            .rotationEffect(.degrees(item.angle))
    }
    private func move(_ item: FreeJournalItem, translation: CGSize) {
        guard !item.locked, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if let group = item.group, items.contains(where: { $0.group == group && $0.locked }) { return }
        if dragStart == nil { dragStart = items; selected = item.id }
        guard let initial = dragStart?.first(where: { $0.id == item.id }) else { return }
        let x = initial.x + translation.width / scale
        let y = initial.y + translation.height / scale
        let gx = (x / 24).rounded() * 24, gy = (y / 24).rounded() * 24
        let others = items.filter { $0.id != item.id && (initial.group == nil || $0.group != initial.group) }
        let xs: [CGFloat] = others.flatMap { other -> [CGFloat] in
            let half = (other.width - initial.width) / 2
            return [other.x, other.x - half, other.x + half]
        }
        let ys: [CGFloat] = others.flatMap { other -> [CGFloat] in
            let half = (other.height - initial.height) / 2
            return [other.y, other.y - half, other.y + half]
        }
        let sx = xs.min(by: { abs($0 - x) < abs($1 - x) })
        let sy = ys.min(by: { abs($0 - y) < abs($1 - y) })
        guideX = sx.flatMap { abs($0 - x) * scale < 8 ? $0 : nil }
        guideY = sy.flatMap { abs($0 - y) * scale < 8 ? $0 : nil }
        items[index].x = guideX ?? (abs(x - gx) * scale < 6 ? gx : x)
        items[index].y = guideY ?? (abs(y - gy) * scale < 6 ? gy : y)
        if let group = initial.group, let originals = dragStart {
            let dx = items[index].x - initial.x, dy = items[index].y - initial.y
            for j in items.indices where items[j].id != item.id && items[j].group == group && !items[j].locked {
                if let old = originals.first(where: { $0.id == items[j].id }) { items[j].x = old.x + dx; items[j].y = old.y + dy }
            }
        }
    }
    private func resizeHandles(_ item: FreeJournalItem) -> some View {
        ZStack {
            ForEach(0..<8) { index in
                let directions: [CGPoint] = [.init(x:-1,y:-1),.init(x:0,y:-1),.init(x:1,y:-1),.init(x:-1,y:0),.init(x:1,y:0),.init(x:-1,y:1),.init(x:0,y:1),.init(x:1,y:1)]
                let d = directions[index]
                Circle().fill(.white).overlay { Circle().stroke(.blue, lineWidth: 2) }
                    .frame(width: 10, height: 10).frame(width: 44, height: 44).contentShape(Rectangle())
                    .position(x: (d.x + 1) * item.width * scale / 2, y: (d.y + 1) * item.height * scale / 2)
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                        guard !item.locked, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
                        if dragStart == nil { dragStart = items }
                        guard let initial = dragStart?.first(where: { $0.id == item.id }) else { return }
                        let a = CGFloat(initial.angle * .pi / 180)
                        let dx = (value.translation.width * cos(a) + value.translation.height * sin(a)) / scale
                        let dy = (-value.translation.width * sin(a) + value.translation.height * cos(a)) / scale
                        let w = min(8000, max(24, initial.width + dx * d.x))
                        let h = min(8000, max(24, initial.height + dy * d.y))
                        let cx = (w - initial.width) * d.x / 2, cy = (h - initial.height) * d.y / 2
                        items[i].width = w; items[i].height = h
                        items[i].x = initial.x + cx * cos(a) - cy * sin(a)
                        items[i].y = initial.y + cx * sin(a) + cy * cos(a)
                    }.onEnded { _ in finishObjectGesture() })
            }
            Image(systemName: "rotate.right")
                .font(.caption).foregroundStyle(.blue).frame(width: 44,height: 44)
                .background(.regularMaterial, in: Circle())
                .position(x: item.width * scale / 2, y: -44)
                .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                    guard !item.locked, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
                    if dragStart == nil { dragStart = items }
                    guard let initial = dragStart?.first(where: { $0.id == item.id }) else { return }
                    items[i].angle = initial.angle + Double(value.translation.width) * 0.8
                }.onEnded { _ in finishObjectGesture() })
        }.frame(width: item.width * scale, height: item.height * scale)
    }
    private func finishObjectGesture() {
        guideX = nil; guideY = nil
        if let before = dragStart, before != items {
            undo.append(FreeJournalSnapshot(items: before, ink: inkData))
            if undo.count > 30 { undo.removeFirst() }
            redo.removeAll()
            scheduleSave()
        }
        dragStart = nil
    }
    private func checkpoint() { undo.append(FreeJournalSnapshot(items: items, ink: inkData)); if undo.count > 30 { undo.removeFirst() }; redo.removeAll() }
    private func stepHistory(back: Bool) {
        let snapshot: FreeJournalSnapshot?
        let current = FreeJournalSnapshot(items: items, ink: inkData)
        if back { snapshot = undo.popLast(); if snapshot != nil { redo.append(current) } }
        else { snapshot = redo.popLast(); if snapshot != nil { undo.append(current) } }
        guard let snapshot else { return }
        applyingHistory = snapshot.ink != inkData
        items = snapshot.items; inkData = snapshot.ink; lastInk = snapshot.ink
        selected = nil; selection = []; scheduleSave()
    }
    private func groupSelection() {
        guard selection.count > 1, !items.contains(where: { selection.contains($0.id) && $0.locked }) else { return }
        checkpoint(); let group = UUID()
        for i in items.indices where selection.contains(items[i].id) { items[i].group = group }
    }
    private func ungroupSelection() {
        let groups = Set(items.filter { selection.contains($0.id) }.compactMap { $0.group })
        guard !groups.isEmpty else { return }
        checkpoint()
        for i in items.indices { if let group = items[i].group, groups.contains(group) { items[i].group = nil } }
    }
    private func transformGroup(_ id: UUID, factor: CGFloat, degrees: Double) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let indices = items.indices.filter { items[$0].id == id || (item.group != nil && items[$0].group == item.group) }
        guard !indices.isEmpty, !indices.contains(where: { items[$0].locked }) else { return }
        let cx = indices.reduce(CGFloat.zero) { $0 + items[$1].x } / CGFloat(indices.count)
        let cy = indices.reduce(CGFloat.zero) { $0 + items[$1].y } / CGFloat(indices.count)
        let a = CGFloat(degrees * .pi / 180)
        guard indices.allSatisfy({ (24...8000).contains(items[$0].width * factor) && (24...8000).contains(items[$0].height * factor) }) else { return }
        checkpoint()
        for i in indices {
            let x = (items[i].x - cx) * factor, y = (items[i].y - cy) * factor
            items[i].x = cx + x * cos(a) - y * sin(a); items[i].y = cy + x * sin(a) + y * cos(a)
            items[i].width *= factor; items[i].height *= factor; items[i].angle += degrees
        }
    }
    private func mutate(_ id: UUID, _ change: (inout FreeJournalItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        checkpoint(); change(&items[i])
    }
    private func add(_ images: [UIImage]) {
        guard !images.isEmpty, !importing else { return }
        importing = true
        let target = boardID
        let origin = CGPoint(x: -pan.width / zoom, y: -pan.height / zoom)
        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) {
                images.enumerated().compactMap { index, image -> FreeJournalItem? in
                    autoreleasepool {
                        guard image.size.width > 0, image.size.height > 0, let data = image.jpegData(compressionQuality: 0.95) else { return nil }
                        return FreeJournalItem(photo: data, x: origin.x + CGFloat(index * 24), y: origin.y + CGFloat(index * 24), width: 240, height: 240 * image.size.height / image.size.width)
                    }
                }
            }.value
            importing = false
            guard boardID == target else { return }
            if prepared.count != images.count { status = "部分照片无法导入" }
            guard !prepared.isEmpty else { return }
            checkpoint(); items.append(contentsOf: prepared); selected = prepared.last?.id; scheduleSave()
        }
    }
    private func tools(in size: CGSize) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                Button { stepHistory(back: true) } label: { toolIcon("arrow.uturn.backward", "撤销") }.disabled(undo.isEmpty)
                Button { stepHistory(back: false) } label: { toolIcon("arrow.uturn.forward", "重做") }.disabled(redo.isEmpty)
                if drawingMode {
                    ColorPicker("笔色", selection: $inkColor).labelsHidden().frame(width: 44)
                    Menu {
                        Button("钢笔") { penKind = 0; erasing = false }
                        Button("铅笔") { penKind = 1; erasing = false }
                        Button("荧光笔") { penKind = 2; erasing = false }
                        ForEach([2, 4, 8, 12, 20], id: \.self) { value in
                            Button("笔宽 \(value)") { inkWidth = CGFloat(value); erasing = false }
                        }
                    } label: { toolIcon("slider.horizontal.3", "画笔") }
                    Button { erasing.toggle() } label: { toolIcon(erasing ? "eraser.fill" : "eraser", "橡皮擦") }
                } else {
                    Menu {
                        Button("App 内照片") { appPicker = true }
                        Button("系统相册") { systemPicker = true }
                    } label: { toolIcon("photo.on.rectangle", "导入照片") }.disabled(importing)
                    Button { editingID = nil; draftText = ""; textEditor = true } label: { toolIcon("textformat", "添加文字") }
                    Button { multiSelect.toggle(); selection = []; selected = nil } label: {
                        toolIcon(multiSelect ? "checkmark.circle.fill" : "checkmark.circle", "多选")
                    }
                    if multiSelect {
                        Menu("组合") {
                            Button("组合所选") { groupSelection() }.disabled(selection.count < 2)
                            Button("解组") { ungroupSelection() }.disabled(selection.isEmpty)
                        }.frame(minWidth: 44, minHeight: 44)
                    }
                }
                Button { drawingMode.toggle(); selected = nil; selection = []; multiSelect = false } label: {
                    toolIcon(drawingMode ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle", drawingMode ? "结束绘画" : "绘画")
                }
                Menu {
                    Button("显示全部") {
                        guard let bounds = contentBounds, !bounds.isEmpty else { return }
                        let available = CGSize(width: max(1, size.width - 48), height: max(1, size.height - 180))
                        zoom = min(8, max(0.1, min(available.width / bounds.width, available.height / bounds.height)))
                        pan = CGSize(width: -bounds.midX * zoom, height: -bounds.midY * zoom)
                        selected = nil; selection = []
                    }
                    Button("回到原点") { zoom = 1; pan = .zero }
                } label: { Text("\(Int(scale * 100))%").font(.caption.monospacedDigit()).frame(minWidth: 48, minHeight: 44) }
            }.frame(minWidth: max(0, size.width - 40))
        }.padding(.horizontal, 8).modifier(PaletteSurface())
    }

    private func toolIcon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle()).accessibilityLabel(label)
    }

    private func photoPreview(_ item: FreeJournalItem, data: Data, scale: CGFloat) -> some View {
        let size = CGSize(width: item.width * scale, height: item.height * scale)
        let rect = item.photoRect(in: size)
        let longest = max(rect.width, rect.height)
        return FreeJournalPreview(id: item.id, data: data, resolution: longest > 800 ? 3200 : longest < 300 ? 800 : 1600)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
            .frame(width: size.width, height: size.height).clipped()
    }

    private var cropSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let item = items.first(where: { $0.id == selected }), let data = item.photo {
                        photoPreview(cropped(item), data: data, scale: 260 / max(item.width, item.height))
                    }
                    HStack { Text("缩放"); Slider(value: $cropValue, in: 0.5...1) }
                    HStack { Text("水平位置"); Slider(value: $cropX, in: -1...1) }
                    HStack { Text("垂直位置"); Slider(value: $cropY, in: -1...1) }
                    Button("重置") { cropValue = 1; cropX = 0; cropY = 0 }
                }.padding()
            }.navigationTitle("裁剪").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { cropEditor = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("应用") {
                            if let id = selected { mutate(id) { $0 = cropped($0) } }
                            cropEditor = false
                        }
                    }
                }
        }
    }

    private func cropped(_ item: FreeJournalItem) -> FreeJournalItem {
        var result = item
        result.crop = cropValue; result.cropX = cropX; result.cropY = cropY
        return result
    }

    private var contentBounds: CGRect? {
        guard let drawing = try? JournalExport.drawing(record) else { return nil }
        return record.bounds(inkBounds: drawing.bounds)
    }

    private func exportBoard() {
        guard !exporting, !importing, save() else { return }
        let snapshot = record
        exporting = true
        status = ""
        Task { @MainActor in
            defer { exporting = false }
            do {
                try await JournalExport.save(snapshot)
                status = "手帐已导出到相册"
            } catch { status = error.localizedDescription }
        }
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                Button("新建空白手帐") {
                    if save() { resetBoard() }
                    history = false
                }
                if indexing { ProgressView("正在读取手帐") }
                ForEach(drafts.filter { $0.matches(draftSearch) }) { draft in
                    Button { restore(draft.id) } label: {
                        HStack {
                            if let image = draft.cover {
                                Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipped()
                            } else {
                                Image(systemName: "book.closed").frame(width: 56, height: 56)
                            }
                            VStack(alignment: .leading) {
                                Text(draft.name).lineLimit(1)
                                if !draft.text.isEmpty { Text(draft.text).font(.caption).lineLimit(1) }
                                Text(draft.date, style: .date).font(.caption).foregroundStyle(.secondary)
                            }
                            if draft.id == destination { Spacer(); Image(systemName: "checkmark") }
                        }
                    }.swipeActions {
                        Button("删除", role: .destructive) { pendingDelete = draft.id; confirmDelete = true }
                    }
                }
            }.searchable(text: $draftSearch, prompt: "搜索名称、正文或 #标签")
                .confirmationDialog("删除此手帐？", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("删除", role: .destructive) {
                        if let url = pendingDelete { deleteDraft(url) }
                        pendingDelete = nil
                    }
                }.navigationTitle("历史手帐")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { history = false } } }
                .task {
                    indexing = true
                    let root = folder
                    let records = await Task.detached(priority: .userInitiated) { BoardSummary.list(root) }.value
                    guard !Task.isCancelled else { return }
                    drafts = records; indexing = false
                }
        }
    }

    private func resetBoard() {
        boardID = UUID(); boardName = "未命名手帐"; items = []
        applyingHistory = !inkData.isEmpty; lastInk = Data(); inkData = Data()
        pan = .zero; zoom = 1
        resetEditing()
    }

    private func resetEditing() {
        dragStart = nil; guideX = nil; guideY = nil
        undo = []; redo = []; selected = nil; selection = []
        multiSelect = false; drawingMode = false; status = ""
    }

    private func deleteDraft(_ url: URL) {
        do {
            if url == destination { saveTask?.cancel(); saveTask = nil }
            try store.delete(url)
            if url == destination { resetBoard() }
            drafts.removeAll { $0.id == url }
        } catch { status = error.localizedDescription; history = false }
    }

    private func restore(_ url: URL) {
        defer { history = false }
        guard url != destination, let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), save() else { return }
        do {
            let record = try FreeJournalRecord.read(url)
            if !record.ink.isEmpty { _ = try PKDrawing(data: record.ink) }
            resetEditing()
            store.didLoad(record, from: url)
            applyingHistory = record.ink != inkData; lastInk = record.ink
            boardID = id; boardName = record.name ?? "未命名手帐"; items = record.items; inkData = record.ink
            pan = record.pan; zoom = min(8, max(0.1, record.zoom))
        } catch { status = "恢复失败：" + error.localizedDescription }
    }

    private var destination: URL { folder.appendingPathComponent(boardID.uuidString).appendingPathExtension("json") }
    private var record: FreeJournalRecord {
        FreeJournalRecord(items: items, ink: inkData, pan: pan, zoom: zoom, name: boardName)
    }
    private func scheduleSave() {
        saveTask?.cancel()
        let id = boardID
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, id == boardID, dragStart == nil else { return }
            store.autosave(record, to: destination) { error in
                if id == boardID { status = "自动保存失败：" + error.localizedDescription }
            }
        }
    }
    @discardableResult private func save(force: Bool = false) -> Bool {
        if dragStart != nil { finishObjectGesture() }
        saveTask?.cancel(); saveTask = nil
        do {
            try store.save(record, to: destination, force: force)
            return true
        } catch { status = "保存失败：" + error.localizedDescription; return false }
    }
}

private struct BoardSummary: Identifiable {
    let id: URL
    let name: String
    let text: String
    let date: Date
    let cover: UIImage?

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || text.localizedCaseInsensitiveContains(query)
    }

    static func list(_ folder: URL) -> [Self] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { url in
            autoreleasepool {
                let value = try? FreeJournalRecord.read(url)
                let photo = value?.items.first(where: { $0.photo != nil })?.photo
                let cover = photo.flatMap { PrintFrame.thumbnail($0, limit: 160) }.map { UIImage(cgImage: $0) }
                let name = value?.name ?? (value == nil ? "无法读取的手帐" : "未命名手帐")
                let text = value?.items.map(\.text).joined(separator: " ") ?? ""
                return Self(id: url, name: name, text: text, date: url.resourceValuesSafeModified, cover: cover)
            }
        }.sorted { $0.date > $1.date }
    }
}

private struct FreeJournalSnapshot { var items: [FreeJournalItem]; var ink: Data }
private struct FreeJournalInk: UIViewRepresentable {
    let canvas: PKCanvasView
    @Binding var data: Data
    let active: Bool
    let offset: CGSize
    let scale: CGFloat
    let color: UIColor
    let width: CGFloat
    let erasing: Bool
    let penKind: Int
    let navigate: (CGPoint, CGFloat, CGPoint) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> PKCanvasView {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panCanvas(_:)))
        pan.minimumNumberOfTouches = 2; pan.maximumNumberOfTouches = 2; pan.delegate = context.coordinator
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinchCanvas(_:)))
        pinch.delegate = context.coordinator
        canvas.addGestureRecognizer(pan); canvas.addGestureRecognizer(pinch)
        return canvas
    }
    func updateUIView(_ view: PKCanvasView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let kind: PKInkingTool.InkType = [.pen, .pencil, .marker][min(2, max(0, penKind))]
        if erasing { view.tool = PKEraserTool(.vector) } else { view.tool = PKInkingTool(kind, color: color, width: max(1, width * scale)) }
        if c.offset != offset || c.scale != scale || c.world != data {
            c.offset = offset; c.scale = scale; c.world = data
            let world = (try? PKDrawing(data: data)) ?? PKDrawing()
            c.updating = true
            c.displayed = world.transformed(using: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.width, ty: offset.height))
            view.drawing = c.displayed
            c.updating = false
        }
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
        var parent: FreeJournalInk
        var offset = CGSize.zero
        var scale: CGFloat = 1
        var world = Data()
        var updating = false
        var displayed = PKDrawing()
        init(_ parent: FreeJournalInk) { self.parent = parent }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { (gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UIPinchGestureRecognizer) || (gestureRecognizer is UIPinchGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer) }
        @objc func panCanvas(_ gesture: UIPanGestureRecognizer) {
            guard parent.active, gesture.state == .changed, let view = gesture.view else { return }
            parent.navigate(gesture.translation(in: view), 1, gesture.location(in: view)); gesture.setTranslation(.zero, in: view)
        }
        @objc func pinchCanvas(_ gesture: UIPinchGestureRecognizer) {
            guard parent.active, gesture.state == .changed, let view = gesture.view else { return }
            parent.navigate(.zero, gesture.scale, gesture.location(in: view)); gesture.scale = 1
        }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !updating, scale > 0, canvasView.drawing != displayed else { return }
            displayed = canvasView.drawing
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.width, ty: offset.height)
            let bytes = displayed.strokes.isEmpty ? Data() : displayed.transformed(using: transform.inverted()).dataRepresentation()
            world = bytes
            parent.data = bytes
        }
    }
}

private struct FreeJournalPreview: View {
    let id: UUID
    let data: Data
    var resolution = 1600
    @State private var preview: UIImage?
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    var body: some View {
        Group {
            if let preview { Image(uiImage: preview).resizable().scaledToFit() }
            else { Color.secondary.opacity(0.12) }
        }.task(id: "\(id.uuidString)-\(resolution)") {
            let key = "\(id.uuidString)-\(resolution)" as NSString
            if let cached = Self.cache.object(forKey: key) { preview = cached; return }
            let bytes = data
            let limit = resolution
            let result = await Task.detached(priority: .utility) { PrintFrame.thumbnail(bytes, limit: limit) }.value
            guard !Task.isCancelled, let result else { return }
            let image = UIImage(cgImage: result)
            Self.cache.setObject(image, forKey: key, cost: result.bytesPerRow * result.height)
            preview = image
        }
    }
}

private extension URL { var resourceValuesSafeModified: Date { (try? resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast } }
