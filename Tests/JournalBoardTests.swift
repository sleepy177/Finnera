import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
struct JournalBoardTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("draft.json")
        let store = JournalBoardStore()
        var board = FreeJournalRecord(items: [], ink: Data(), pan: .zero, zoom: 1)
        try store.save(board, to: file)
        assert(!FileManager.default.fileExists(atPath: file.path))
        try store.save(board, to: file, force: true)
        assert(FileManager.default.fileExists(atPath: file.path))
        let item = FreeJournalItem(text: "海边 #旅行", x: -150, y: 130, width: 200, height: 80, angle: 90,
                                   crop: 0.5, cropX: 1, cropY: -1)
        let frame = item.bounds
        assert(abs(frame.width - 80) < 0.001 && abs(frame.height - 200) < 0.001)
        assert(frame.midX == item.x && frame.midY == item.y)
        let photo = item.photoRect(in: CGSize(width: 150, height: 80))
        assert(photo == CGRect(x: 0, y: -80, width: 300, height: 160))
        board.items = [item]
        let ink = CGRect(x: 200, y: -20, width: 40, height: 20)
        assert(board.bounds(inkBounds: ink) == frame.union(ink))
        assert(board.bounds(inkBounds: .null) == frame)
        board.ink = Data([1, 2, 3])
        board.pan = CGSize(width: -3, height: 7)
        board.zoom = 2.25
        store.autosave(board, to: file) { fatalError($0.localizedDescription) }
        board.name = "🌊"
        try store.save(board, to: file)
        let latest = try FreeJournalRecord.read(file)
        assert(latest == board)
        var invalid = board
        invalid.zoom = .infinity
        do { try store.save(invalid, to: file); fatalError("Unexpected write") }
        catch is EncodingError {}
        let preserved = try FreeJournalRecord.read(file)
        assert(preserved == board)
        board.items = []
        board.ink = Data()
        try store.save(board, to: file)
        let cleared = try FreeJournalRecord.read(file)
        assert(cleared == board)
        board.items = [item]
        store.autosave(board, to: file) { fatalError($0.localizedDescription) }
        try store.delete(file)
        assert(!FileManager.default.fileExists(atPath: file.path))
        try JSONEncoder().encode([item]).write(to: file)
        let old = try FreeJournalRecord.read(file)
        assert(old.items == [item] && old.ink.isEmpty && old.zoom == 1 && old.pan == .zero)
        try JSONEncoder().encode([item, item]).write(to: file)
        do { _ = try FreeJournalRecord.read(file); fatalError("Duplicate identities") }
        catch CocoaError.fileReadCorruptFile {}
        print("Journal draft, recovery, crop and content bounds tests passed")
    }
}
