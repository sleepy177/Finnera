import SwiftUI
import PencilKit
import Photos

struct JournalText: View {
    let item: FreeJournalItem
    let scale: CGFloat

    var body: some View {
        Text(item.text).font(.system(size: 22 * scale)).multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .frame(width: item.width * scale, height: item.height * scale)
            .clipped()
    }
}

enum JournalExport {
    static func drawing(_ record: FreeJournalRecord) throws -> PKDrawing {
        record.ink.isEmpty ? PKDrawing() : try PKDrawing(data: record.ink)
    }

    @MainActor static func save(_ record: FreeJournalRecord) async throws {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { throw Failure.permission }
        let ink = try drawing(record)
        let content = record.bounds(inkBounds: ink.bounds)
        guard !content.isEmpty else { throw Failure.empty }
        let rect = content.insetBy(dx: -24, dy: -24)
        let scale = min(4, 4096 / max(rect.width, rect.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        var incomplete = false
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
            let context = renderer.cgContext
            context.translateBy(x: -rect.minX, y: -rect.minY)
            UIColor.black.setFill()
            context.fill(rect)
            for item in record.items {
                autoreleasepool {
                    context.saveGState()
                    defer { context.restoreGState() }
                    context.translateBy(x: item.x, y: item.y)
                    context.rotate(by: CGFloat(item.angle) * .pi / 180)
                    context.translateBy(x: -item.width / 2, y: -item.height / 2)
                    let box = CGRect(x: 0, y: 0, width: item.width, height: item.height)
                    context.clip(to: box)
                    context.setAlpha(CGFloat(item.opacity ?? 1))
                    if let data = item.photo {
                        let area = item.photoRect(in: box.size)
                        let limit = max(1, min(4096, Int(ceil(max(area.width, area.height) * scale))))
                        guard let photo = PrintFrame.thumbnail(data, limit: limit) else { incomplete = true; return }
                        let fit = min(area.width / CGFloat(photo.width), area.height / CGFloat(photo.height))
                        let w = CGFloat(photo.width) * fit, h = CGFloat(photo.height) * fit
                        UIImage(cgImage: photo).draw(in: CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h))
                    } else {
                        let text = ImageRenderer(content: JournalText(item: item, scale: 1))
                        text.scale = scale
                        guard let rendered = text.uiImage else { incomplete = true; return }
                        rendered.draw(in: box)
                    }
                }
            }
            if !ink.strokes.isEmpty {
                UITraitCollection(userInterfaceStyle: .dark).performAsCurrent {
                    ink.image(from: rect, scale: scale).draw(in: rect)
                }
            }
        }
        guard !incomplete else { throw Failure.render }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    enum Failure: LocalizedError {
        case permission, empty, render
        var errorDescription: String? {
            switch self {
            case .permission: return "请允许向相册添加照片"
            case .empty: return "手帐还是空的"
            case .render: return "部分内容无法导出，已保留草稿"
            }
        }
    }
}
