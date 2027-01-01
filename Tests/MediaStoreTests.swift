import Foundation

@main struct MediaStoreTests {
    static func main() async throws {
        let fm = FileManager.default
        let location = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: location, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: location) }
        let store = MediaStore(root: location.appendingPathComponent("Moments"))
        let original = Data([255, 216, 1, 2, 3]), recipe = Data("v1".utf8), altered = Data("changed".utf8)
        let live = location.appendingPathComponent("FinneraLive.mov")
        try Data([42]).write(to: live)
        let legacy = location.appendingPathComponent("FinneraDraft.plist")
        let old = ["photo": original, "recipe": recipe, "live": Data([1])]
        try PropertyListEncoder().encode(old).write(to: legacy)
        try await store.migrateDraft()
        try await store.migrateDraft()
        var index = try await store.index()
        assert(index.items.count == 1 && index.unreadable == 0)
        let first = index.items[0]
        let loaded = try await store.packet(first)
        assert(first.kind == .live && loaded.original == original && loaded.recipe == recipe)
        assert(!fm.fileExists(atPath: legacy.path))
        let motion = try Data(contentsOf: loaded.motion!)
        assert(motion == Data([42]))
        let input = PhotoPacket(image: original, original: original, recipe: recipe, date: Date(),
                                latitude: 36, longitude: 115, fusion: Data([7]), raw: Data([9]))
        let capture = try await store.create(input)
        assert(capture.pending && capture.current == capture.original)
        let edit = try await store.edit(capture, image: altered, recipe: altered)
        assert(edit.current != edit.original && edit.history.count == 2)
        do { _ = try await store.edit(capture, image: recipe, recipe: recipe); fatalError("Stale edit accepted") }
        catch MediaStore.Problem.changed {}
        do { _ = try await store.edit(edit, image: Data(), recipe: recipe); fatalError("Empty image accepted") }
        catch MediaStore.Problem.invalid {}
        let keep = try await store.update(edit, favorite: true, removeLocation: true, fileAway: true)
        let reopened = MediaStore(root: store.root)
        let packet = try await reopened.packet(keep)
        assert(packet.latitude == nil && packet.longitude == nil && packet.original == original)
        assert(packet.fusion == Data([7]) && packet.raw == Data([9]) && packet.image == altered)
        assert(!keep.pending && keep.favorite && keep.history.map(\.recipe) == [recipe, altered])
        let interrupted = location.appendingPathComponent("Recording-Dual-abcd.mov")
        try Data([2, 3]).write(to: interrupted)
        let pending = try await reopened.pendingMovies()
        // Foundation may return a relative file URL or resolve the macOS /var symlink.
        assert(pending.count == 1, "Unexpected pending files: \(pending.map(\.lastPathComponent))")
        assert(pending[0].resolvingSymlinksInPath().standardizedFileURL.path ==
               interrupted.resolvingSymlinksInPath().standardizedFileURL.path)
        let bytes = try Data(contentsOf: pending[0])
        assert(bytes == Data([2, 3]))
        let movie = try await reopened.importMovie(interrupted, date: Date(), origin: .dual, systemID: nil)
        assert(movie.kind == .video && !movie.pending && fm.fileExists(atPath: interrupted.path))
        let archiveCopy = try await reopened.data(movie, resource: movie.current)
        assert(archiveCopy == Data([2, 3]))
        try await reopened.delete(keep)
        index = try await reopened.index()
        assert(index.items.count == 2 && index.items.contains(first) && index.items.contains(movie))
        do { _ = try await reopened.data(movie, resource: "../other"); fatalError("Read outside resource list") }
        catch MediaStore.Problem.unreadable {}
        let staged = try await reopened.create(PhotoPacket(image: original, original: original, recipe: recipe,
            date: Date(), raw: Data([29])))
        let interruptedShot = try await store.packet(staged)
        assert(interruptedShot.image == original && interruptedShot.raw == Data([29]))
        let final = try await store.finishCapture(staged, image: altered, recipe: altered, fusion: Data([61]))
        let stack = try await reopened.packet(final)
        assert(stack.original == original && stack.raw == Data([29]) && stack.fusion == Data([61]))
        assert(stack.image == altered && stack.recipe == altered && final.history.count == 1)
        do { _ = try await store.finishCapture(staged, image: altered, recipe: recipe, fusion: nil)
            fatalError("duplicate callback replaced completed capture") } catch MediaStore.Problem.changed {}
        try await reopened.delete(final)
        let onlyRaw = try await store.create(PhotoPacket(image: original, original: original, recipe: recipe,
            date: Date(), raw: original))
        assert(onlyRaw.raw == onlyRaw.original && onlyRaw.original.hasSuffix(".dng"))
        try await reopened.delete(onlyRaw)
        let broken = reopened.directory(UUID())
        try fm.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data([0xff]).write(to: broken.appendingPathComponent("record.plist"))
        index = try await reopened.index()
        assert(index.unreadable == 1 && index.items.count == 2)
        print("MediaStore passed • migration, motion pair, sidecars, history, revision conflicts, failed edits, privacy, video recovery, integrity")
    }
}
