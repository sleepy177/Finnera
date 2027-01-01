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
    var resumeDraft = false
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
    private var fontName: String { ["HelveticaNeue", "Noteworthy-Bold", "ChalkboardSE-Regular", "BradleyHandITCTT-Bold"][fontIndex] }
    private var draftURL: URL { FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("JournalDraft.plist") }
    @State private var ink: Color = .white
    @State private var paper = false
    @State private var width: CGFloat = 4
    @State private var board: CGSize = .zero
    @State private var status = ""
    @State private var saving = false
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                Text("影像手账").font(.headline)
                Spacer()
                Button("保存") { export() }.disabled(saving || board.width <= 0)
            }.padding(.horizontal)
            GeometryReader { proxy in
                let ratio = photo.size.width / max(1,photo.size.height)
                let w = min(proxy.size.width, proxy.size.height * ratio)
                let h = w / ratio
                ZStack {
                    journalBackground(size: CGSize(width:w,height:h))
                    if frameStyle != 0 { Rectangle().strokeBorder(frameStyle == 2 ? Color.black : Color.white,lineWidth:w*0.045).allowsHitTesting(false) }
                    JournalCanvas(canvas: canvas)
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
                 .onAppear { board = CGSize(width:w,height:h); updateInk(); if resumeDraft && !restoredDraft { restoredDraft = true; loadDraft() } }
                 .onChange(of: w) { _ in board = CGSize(width:w,height:h) }
                 .onChange(of: h) { _ in board = CGSize(width:w,height:h) }
            }
            TextField("添加一段笔记", text: $note).textFieldStyle(.roundedBorder).padding(.horizontal)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    Menu("画笔") { ForEach(0..<3) { i in Button(["钢笔","铅笔","荧光笔"][i]) { pen = i; updateInk() } } }
                    Menu("字体") { ForEach(0..<4) { i in Button(["标准","手写","粉笔","随笔"][i]) { fontIndex = i } } }
                    Button(editingText ? "绘画" : "移动文字") { editingText.toggle() }
                    Menu("装饰") { ForEach(["","♡","✦","✿","— 记忆 —",DateFormatter.localizedString(from:Date(),dateStyle:.medium,timeStyle:.none)],id:\.self) { item in Button(item.isEmpty ? "无" : item) { sticker = item } } }
                    Menu("相纸") { ForEach(0..<3) { i in Button(["无","白边","黑边"][i]) { frameStyle = i } } }
                    Button("加照片") { picking = true }
                    Button("布局") { layout = (layout+1)%2 }
                    Button("存草稿") { saveDraft() }
                    Button("读草稿") { loadDraft() }
                }.padding(.horizontal)
            }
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
         .sheet(isPresented:$picking) { JournalPicker { images in extras = Array(images.prefix(3)); picking = false } }
    }
    private func updateInk() { canvas.tool = PKInkingTool([PKInkingTool.InkType.pen,.pencil,.marker][pen], color: UIColor(ink), width: width) }
    private func cells(_ size: CGSize) -> [CGRect] {
        let count = extras.count+1
        if count == 1 { return [CGRect(origin:.zero,size:size)] }
        return (0..<count).map { i in
            if layout == 0 { return CGRect(x:0,y:CGFloat(i)*size.height/CGFloat(count),width:size.width,height:size.height/CGFloat(count)) }
            let rows = CGFloat((count+1)/2)
            return CGRect(x:CGFloat(i%2)*size.width/2,y:CGFloat(i/2)*size.height/rows,width:size.width/2,height:size.height/rows)
        }
    }
    private func journalBackground(size:CGSize) -> some View {
        ZStack(alignment:.topLeading) {
            ForEach(Array(cells(size).enumerated()),id:\.offset) { pair in
                Image(uiImage:([photo]+extras)[pair.offset]).resizable().scaledToFill()
                    .frame(width:pair.element.width,height:pair.element.height).clipped()
                    .position(x:pair.element.midX,y:pair.element.midY)
            }
        }.frame(width:size.width,height:size.height)
    }
    private func saveDraft() {
        do {
            let data: [String:Any] = ["drawing":canvas.drawing.dataRepresentation(),"note":note,"sticker":sticker,"x":Double(position.x),"y":Double(position.y),"angle":angle,"scale":noteScale,"font":fontIndex,"frame":frameStyle,"layout":layout,"paper":paper,"w":Double(board.width),"h":Double(board.height),"photo":photo.jpegData(compressionQuality:0.9) ?? Data(),"extras":extras.compactMap{$0.jpegData(compressionQuality:0.9)}]
            try FileManager.default.createDirectory(at:draftURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try PropertyListSerialization.data(fromPropertyList:data,format:.binary,options:0).write(to:draftURL,options:.atomic)
            status = "草稿已保存"
        } catch { status = error.localizedDescription }
    }
    private func loadDraft() {
        do {
            let data = try Data(contentsOf:draftURL)
            guard let d = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) as? [String:Any],
                  let original = d["photo"] as? Data, (resumeDraft || original == photo.jpegData(compressionQuality:0.9)),
                  let drawing = d["drawing"] as? Data else { status = "草稿与当前照片不匹配"; return }
            let oldW = d["w"] as? Double ?? 0, oldH = d["h"] as? Double ?? 0
            let restored = try PKDrawing(data:drawing)
            canvas.drawing = oldW > 0 && oldH > 0 && board.width > 0 ? restored.transformed(using:CGAffineTransform(scaleX:board.width/CGFloat(oldW),y:board.height/CGFloat(oldH))) : restored
            note = d["note"] as? String ?? ""; sticker = d["sticker"] as? String ?? ""
            position = CGPoint(x:d["x"] as? Double ?? 0.5,y:d["y"] as? Double ?? 0.8)
            angle = d["angle"] as? Double ?? 0; noteScale = d["scale"] as? Double ?? 1
            fontIndex = min(3,max(0,d["font"] as? Int ?? 0)); frameStyle = d["frame"] as? Int ?? 0
            layout = d["layout"] as? Int ?? 0; paper = d["paper"] as? Bool ?? false
            extras = (d["extras"] as? [Data] ?? []).compactMap{UIImage(data:$0)}
            status = "草稿已恢复"
        } catch { status = error.localizedDescription }
    }
    private func export() {
        guard board.width > 0, board.height > 0, !saving else { return }
        saving = true
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        let scale = size.width / board.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawing = canvas.drawing.image(from: CGRect(origin:.zero,size:board),scale:scale)
        let result = UIGraphicsImageRenderer(size:size,format:format).image { ctx in
            for (image,rect) in zip([photo]+extras,cells(size)) {
                ctx.cgContext.saveGState(); ctx.cgContext.clip(to:rect)
                let factor = max(rect.width/image.size.width,rect.height/image.size.height)
                let w = image.size.width*factor, h = image.size.height*factor
                image.draw(in:CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h))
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

private struct JournalPicker: UIViewControllerRepresentable {
    let completion: ([UIImage])->Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context:Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(); config.filter = .images; config.selectionLimit = 3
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


struct JournalLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var entry: Entry?
    @State private var draft: UIImage?
    private struct Entry: Identifiable {
        let id = UUID()
        let photo: UIImage
        let resume: Bool
    }
    private func refresh() {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JournalDraft.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any], let photo = dict["photo"] as? Data else { draft = nil; return }
        draft = UIImage(data: photo)
    }
    var body: some View {
        NavigationView {
            List {
                Button { picking = true } label: { Label("从相册新建手账", systemImage: "photo.on.rectangle") }
                if let draft = draft {
                    Button { entry = Entry(photo: draft, resume: true) } label: {
                        HStack {
                            Image(uiImage: draft).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 12))
                            Label("继续上次草稿", systemImage: "pencil")
                        }
                    }
                } else { Text("暂无保存的草稿").foregroundColor(.secondary) }
            }
            .navigationTitle("影像手账")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.navigationViewStyle(.stack)
        .onAppear { refresh() }
        .sheet(isPresented: $picking, onDismiss: { }) {
            JournalPicker { images in
                picking = false
                if let photo = images.first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { entry = Entry(photo: photo, resume: false) }
                }
            }
        }
        .sheet(item: $entry, onDismiss: refresh) { item in
            JournalEditor(photo: item.photo, captureDate: Date(), captureLocation: nil, resumeDraft: item.resume)
        }
    }
}
