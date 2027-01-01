import Foundation

/// Indexes only small manifests. Originals and motion resources are immutable.
/// Publishing a new manifest is the last step in a transaction.
struct Moment: Codable, Identifiable, Equatable {
    struct Version: Codable, Equatable, Identifiable {
        var id = UUID()
        var date = Date()
        let recipe: Data
    }
    enum Kind: String, Codable { case photo, live, video }
    enum Origin: String, Codable { case camera, dual, imported, legacy }
    var schema = 1
    var id: UUID
    var date: Date
    var kind: Kind
    var origin: Origin
    var name: String
    var original: String
    var current: String
    var fusion: String?
    var raw: String?
    var motion: String?
    var latitude: Double?
    var longitude: Double?
    var favorite = false
    var pending = true
    var history = [Version]()
    var revision = UUID()
    var parent: UUID?
    var systemID: String?

    var editable: Bool { kind == .photo }
    var source: String { fusion ?? original }
    var recipe: Data? { history.last?.recipe }
    var resources: [String] { [original, current, fusion, raw, motion].compactMap { $0 } }
}

struct PhotoPacket {
    var image: Data
    var original: Data
    var recipe: Data
    var date: Date
    var origin: Moment.Origin = .camera
    var latitude: Double?
    var longitude: Double?
    var fusion: Data?
    var raw: Data?
    var motion: URL?
    var parent: UUID?
    var name = ""
}

actor MediaStore {
    static let shared = MediaStore()
    nonisolated static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    nonisolated let root: URL
    private let fm = FileManager.default
    init(root: URL = support.appendingPathComponent("Moments", isDirectory: true)) { self.root = root }

    enum Problem: LocalizedError {
        case changed, unreadable, newer, invalid
        var errorDescription: String? {
            switch self {
            case .changed: return "文件已更改，请重新打开后再编辑"
            case .unreadable: return "影像文件不完整，已保留现有数据"
            case .newer: return "请升级 Finnera 后再打开此版本"
            case .invalid: return "无法保存空白影像"
            }
        }
    }

    nonisolated func directory(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    nonisolated func file(_ item: Moment, _ resource: String) -> URL {
        directory(item.id).appendingPathComponent(resource)
    }
    private func manifest(_ id: UUID) -> URL { directory(id).appendingPathComponent("record.plist") }
    private func validate(_ item: Moment, id: UUID) throws {
        guard item.schema == 1 else { throw Problem.newer }
        guard item.id == id, item.resources.allSatisfy({ name in
            !name.isEmpty && name != "." && name != ".." && !name.contains("/") && name != "record.plist"
        }), item.kind != .live || item.motion != nil else { throw Problem.unreadable }
    }
    private func read(_ id: UUID) throws -> Moment {
        let item = try PropertyListDecoder().decode(Moment.self, from: Data(contentsOf: manifest(id)))
        try validate(item, id: id)
        return item
    }
    private func commit(_ item: Moment) throws {
        try validate(item, id: item.id)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(item).write(to: manifest(item.id), options: .atomic)
    }
    private func checked(_ item: Moment) throws -> Moment {
        let current = try read(item.id)
        guard current.revision == item.revision else { throw Problem.changed }
        return current
    }
    func index() throws -> (items: [Moment], unreadable: Int) {
        guard fm.fileExists(atPath: root.path) else { return ([], 0) }
        var records = [Moment](), unreadable = 0
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            do { records.append(try read(id)) } catch { unreadable += 1 }
        }
        return (records.sorted { $0.date > $1.date }, unreadable)
    }
    /// Use the container signature, never the requested camera format, for the extension.
    nonisolated static func suffix(_ data: Data) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if data.starts(with: [0x49, 0x49, 0x2A, 0]) || data.starts(with: [0x4D, 0x4D, 0, 0x2A]) { return "tiff" }
        if data.count >= 12, String(decoding: data.dropFirst(4).prefix(4), as: UTF8.self) == "ftyp" {
            return String(decoding: data.dropFirst(8).prefix(4), as: UTF8.self) == "avif" ? "avif" : "heic"
        }
        return "jpg"
    }
    private func install(_ data: Data, name: String, in id: UUID) throws -> String {
        guard !data.isEmpty else { throw Problem.invalid }
        let resource = name + "." + Self.suffix(data)
        try data.write(to: directory(id).appendingPathComponent(resource), options: .atomic)
        return resource
    }
    func create(_ packet: PhotoPacket, pending: Bool = true, id: UUID = UUID()) throws -> Moment {
        let folder = directory(id)
        guard !fm.fileExists(atPath: folder.path) else { throw Problem.changed }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let singleRAW = packet.raw != nil && packet.raw == packet.original
            let original = singleRAW ? "Capture.dng" : try install(packet.original, name: "Original", in: id)
            let current = packet.image == packet.original ? original : try install(packet.image, name: "Developed", in: id)
            var item = Moment(id: id, date: packet.date, kind: packet.motion == nil ? .photo : .live,
                              origin: packet.origin, name: packet.name, original: original, current: current)
            item.pending = pending
            item.latitude = packet.latitude
            item.longitude = packet.longitude
            item.parent = packet.parent
            if let data = packet.fusion { item.fusion = try install(data, name: "Fusion", in: id) }
            if let raw = packet.raw, !raw.isEmpty {
                item.raw = "Capture.dng"
                try raw.write(to: folder.appendingPathComponent("Capture.dng"), options: .atomic)
            }
            if let movie = packet.motion {
                try fm.copyItem(at: movie, to: folder.appendingPathComponent("Motion.mov"))
                item.motion = "Motion.mov"
            }
            item.history = [.init(recipe: packet.recipe)]
            try commit(item)
            return item
        } catch {
            // This newly created directory was never published. The caller owns all inputs.
            try? fm.removeItem(at: folder)
            throw error
        }
    }
    func data(_ item: Moment, resource: String) throws -> Data {
        let current = try checked(item)
        guard current.resources.contains(resource) else { throw Problem.unreadable }
        let data = try Data(contentsOf: file(current, resource), options: .mappedIfSafe)
        guard !data.isEmpty else { throw Problem.unreadable }
        return data
    }
    func packet(_ item: Moment) throws -> PhotoPacket {
        let original = try data(item, resource: item.original)
        let image = item.current == item.original ? original : try data(item, resource: item.current)
        return try PhotoPacket(image: image, original: original, recipe: item.recipe ?? Data(), date: item.date,
                               origin: item.origin, latitude: item.latitude, longitude: item.longitude,
                               fusion: item.fusion.map { try data(item, resource: $0) },
                               raw: item.raw.map { try data(item, resource: $0) },
                               motion: item.motion.map { file(item, $0) }, parent: item.parent, name: item.name)
    }
    /// A single-frame archive has already been published before expensive fusion and processing.
    /// If this step fails or the process is terminated, that earlier packet remains readable.
    func finishCapture(_ item: Moment, image: Data, recipe: Data, fusion: Data?) throws -> Moment {
        var next = try checked(item)
        guard item.pending && item.kind == .photo && item.history.count == 1 && item.current == item.original else {
            throw Problem.changed
        }
        let token = UUID().uuidString
        var writes = [String]()
        do {
            let raw = try data(item, resource: item.original)
            if let fusion {
                let name = try install(fusion, name: "Fusion-" + token, in: item.id)
                writes.append(name); next.fusion = name
            }
            if image != raw {
                let name = try install(image, name: "Developed-" + token, in: item.id)
                writes.append(name); next.current = name
            }
            next.history = [.init(recipe: recipe)]
            next.revision = UUID()
            try commit(next)
            return next
        } catch {
            for name in writes { try? fm.removeItem(at: file(item, name)) }
            throw error
        }
    }
    /// Optimistic revision checks prevent stale editors in another window from overwriting new work.
    func edit(_ item: Moment, image: Data, recipe: Data) throws -> Moment {
        var next = try checked(item)
        guard next.editable else { throw Problem.invalid }
        let name = try install(image, name: UUID().uuidString, in: item.id)
        next.current = name
        next.revision = UUID()
        if next.recipe != recipe { next.history.append(.init(recipe: recipe)) }
        do { try commit(next) } catch { try? fm.removeItem(at: file(next, name)); throw error }
        if !next.resources.contains(item.current) { try? fm.removeItem(at: file(item, item.current)) }
        return next
    }
    func update(_ item: Moment, favorite: Bool? = nil, removeLocation: Bool = false,
                fileAway: Bool = false, systemID: String? = nil) throws -> Moment {
        var next = try checked(item)
        if let favorite { next.favorite = favorite }
        if removeLocation { next.latitude = nil; next.longitude = nil }
        if fileAway { next.pending = false }
        if let systemID { next.systemID = systemID }
        next.revision = UUID()
        try commit(next)
        return next
    }
    func delete(_ item: Moment) throws {
        let current = try checked(item)
        try fm.removeItem(at: directory(current.id))
    }
    func importMovie(_ url: URL, date: Date, origin: Moment.Origin, systemID: String?) throws -> Moment {
        let id = UUID(), folder = directory(id)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let name = "Original.mov"
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw Problem.invalid }
            try fm.copyItem(at: url, to: folder.appendingPathComponent(name))
            var item = Moment(id: id, date: date, kind: .video, origin: origin, name: "", original: name, current: name)
            item.pending = false
            item.systemID = systemID
            try commit(item)
            return item
        } catch { try? fm.removeItem(at: folder); throw error }
    }

    func pendingMovies() throws -> [URL] {
        let parent = root.deletingLastPathComponent()
        guard fm.fileExists(atPath: parent.path) else { return [] }
        return try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)
            .filter { ($0.lastPathComponent == "FinneraMovie.mov" || $0.lastPathComponent.hasPrefix("Recording-")) && $0.pathExtension == "mov" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    nonisolated static func newMovie(dual: Bool) throws -> URL {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("Recording-" + (dual ? "Dual-" : "") + UUID().uuidString + ".mov")
    }

    /// Read through the pre-Studio plist. Repeated launches after a crash use the same UUID.
    func migrateDraft() throws {
        let parent = root.deletingLastPathComponent()
        let legacy = parent.appendingPathComponent("FinneraDraft.plist")
        guard fm.fileExists(atPath: legacy.path) else { return }
        let marker = parent.appendingPathComponent("Migration.plist")
        let id: UUID
        if let bytes = try? Data(contentsOf: marker), let existing = try? JSONDecoder().decode(UUID.self, from: bytes) {
            id = existing
        } else {
            id = UUID()
            try JSONEncoder().encode(id).write(to: marker, options: .atomic)
        }
        let live = parent.appendingPathComponent("FinneraLive.mov")
        if !fm.fileExists(atPath: manifest(id).path) {
            let decoder = PropertyListDecoder()
            let draft = try decoder.decode([String: Data].self, from: Data(contentsOf: legacy, options: .mappedIfSafe))
            guard let photo = draft["photo"] else { throw Problem.unreadable }
            let date = draft["date"].flatMap { try? decoder.decode([Date].self, from: $0) }?.first
            var packet = PhotoPacket(image: photo, original: draft["original"] ?? photo, recipe: draft["recipe"] ?? Data(),
                                     date: date ?? Date(), origin: .legacy, fusion: draft["fusion"])
            if let data = draft["location"], let values = try? decoder.decode([Double].self, from: data), values.count == 2 {
                packet.latitude = values[0]; packet.longitude = values[1]
            }
            if draft["live"] != nil && fm.fileExists(atPath: live.path) { packet.motion = live }
            if fm.fileExists(atPath: directory(id).path) {
                // Preserve any incomplete earlier migration; never remove the user's only copy.
                try fm.moveItem(at: directory(id), to: parent.appendingPathComponent("Recovery-" + UUID().uuidString))
            }
            _ = try create(packet, id: id)
        }
        let migrated = try read(id)
        _ = try packet(migrated)
        if let motion = migrated.motion {
            guard fm.fileExists(atPath: file(migrated, motion).path) else { throw Problem.unreadable }
        }
        try fm.removeItem(at: legacy)
        if migrated.motion != nil { try? fm.removeItem(at: live) }
        try? fm.removeItem(at: marker)
    }
}
