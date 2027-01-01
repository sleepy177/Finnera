import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Freeform board: independent objects in a shared world coordinate system.
struct FreeJournalItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var photo: Data? = nil
    var text = ""
    var x: CGFloat = 0
    var y: CGFloat = 0
    var width: CGFloat = 220
    var height: CGFloat = 180
    var angle: Double = 0
    var locked = false
    var opacity: Double? = nil
    var group: UUID? = nil
    var crop: CGFloat? = nil
    var cropX: CGFloat? = nil
    var cropY: CGFloat? = nil
}

struct FreeJournalRecord: Codable, Equatable {
    var items: [FreeJournalItem]
    var ink: Data
    var pan: CGSize
    var zoom: CGFloat
    var name: String? = nil
}

extension FreeJournalItem {
    var bounds: CGRect {
        let radians = CGFloat(angle.truncatingRemainder(dividingBy: 360)) * .pi / 180
        let c = abs(cos(radians)), s = abs(sin(radians))
        let w = c * width + s * height, h = s * width + c * height
        return CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
    }

    // The editor, crop sheet and renderer use the same normalized positioning.
    func photoRect(in box: CGSize) -> CGRect {
        let factor = 1 / min(1, max(0.5, crop ?? 1))
        let w = box.width * factor, h = box.height * factor
        let x = (box.width - w) * (1 - min(1, max(-1, cropX ?? 0))) / 2
        let y = (box.height - h) * (1 - min(1, max(-1, cropY ?? 0))) / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

extension FreeJournalRecord {
    static func read(_ url: URL) throws -> Self {
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let decoder = JSONDecoder()
        let record: Self
        if let current = try? decoder.decode(Self.self, from: bytes) {
            record = current
        } else {
            let legacy = try decoder.decode([FreeJournalItem].self, from: bytes)
            record = Self(items: legacy, ink: Data(), pan: .zero, zoom: 1)
        }
        guard Set(record.items.map(\.id)).count == record.items.count,
              record.items.allSatisfy({ $0.width > 0 && $0.height > 0 && $0.width <= 100_000 && $0.height <= 100_000 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return record
    }

    func bounds(inkBounds: CGRect) -> CGRect {
        let initial = inkBounds.isEmpty ? CGRect.null : inkBounds
        return items.reduce(initial) { $0.union($1.bounds) }
    }
}

// Serialize autosaves and explicit saves so an older write can never replace a newer edit.
final class JournalBoardStore {
    private let queue = DispatchQueue(label: "finnera.journal.files", qos: .utility)
    private var last: (URL, FreeJournalRecord)?

    private func write(_ record: FreeJournalRecord, to url: URL, force: Bool) throws {
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists, last?.0 == url, last?.1 == record { return }
        if !force && !exists && record.items.isEmpty && record.ink.isEmpty { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
        last = (url, record)
    }

    func autosave(_ record: FreeJournalRecord, to url: URL, failure: @escaping (Error) -> Void) {
        queue.async {
            do { try self.write(record, to: url, force: false) }
            catch { DispatchQueue.main.async { failure(error) } }
        }
    }

    func save(_ record: FreeJournalRecord, to url: URL, force: Bool = false) throws {
        try queue.sync { try write(record, to: url, force: force) }
    }

    func delete(_ url: URL) throws {
        try queue.sync {
            try FileManager.default.removeItem(at: url)
            if last?.0 == url { last = nil }
        }
    }

    func didLoad(_ record: FreeJournalRecord, from url: URL) {
        queue.sync { last = (url, record) }
    }
}
