import XCTest
@testable import LiveDesk

@MainActor
final class LiveDeskTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveDeskTests-\(UUID().uuidString)")
        AppPaths.root = root
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makePNG(named name: String) throws -> URL {
        let image = NSImage(size: NSSize(width: 8, height: 4), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try png.write(to: url)
        return url
    }

    func testImportCopiesFileAndPersists() async throws {
        let source = try makePNG(named: "sky.png")
        let store = LibraryStore()
        let skipped = await store.importFiles([source, root.appendingPathComponent("notes.txt")])

        XCTAssertEqual(skipped, ["notes.txt"])
        XCTAssertEqual(store.items.count, 1)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.title, "sky")
        XCTAssertEqual(item.kind, .image)
        XCTAssertGreaterThan(item.pixelWidth, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.fileURL.path))

        XCTAssertEqual(LibraryStore().items.map(\.id), [item.id])
    }

    func testRemoveDeletesFile() async throws {
        let store = LibraryStore()
        await store.importFiles([try makePNG(named: "a.png")])
        let item = try XCTUnwrap(store.items.first)
        store.remove(item.id)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.fileURL.path))
    }

    func testMediaKindDetection() {
        XCTAssertEqual(MediaProbe.kind(of: URL(fileURLWithPath: "/tmp/a.MP4")), .video)
        XCTAssertEqual(MediaProbe.kind(of: URL(fileURLWithPath: "/tmp/a.mov")), .video)
        XCTAssertEqual(MediaProbe.kind(of: URL(fileURLWithPath: "/tmp/a.heic")), .image)
        XCTAssertNil(MediaProbe.kind(of: URL(fileURLWithPath: "/tmp/a.txt")))
    }

    func testSaverConfigRoundTripAndDefaults() throws {
        var config = SaverConfig()
        config.videos = ["a.mp4", "b.mov"]
        config.scaling = .fit
        let decoded = try JSONDecoder().decode(SaverConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded, config)
        XCTAssertTrue(SaverConfig().muted)
    }

    func testShellQuoteEscapesSingleQuotes() {
        XCTAssertEqual(Shell.quote("/a b/it's.mov"), "'/a b/it'\\''s.mov'")
    }

    func testGuardedCopyOnlyCopiesRegularFilesOfTheOwner() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("it's source.mov")
        let link = root.appendingPathComponent("link.mov")
        let destination = root.appendingPathComponent("aerial.mov")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: destination)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)

        func copy(_ url: URL, owner: uid_t = getuid()) throws {
            try Shell.run("/bin/sh", ["-c", AerialLockScreenService.guardedCopyCommand(
                from: url, over: destination, owner: owner)])
        }

        XCTAssertThrowsError(try copy(link))
        XCTAssertThrowsError(try copy(source, owner: getuid() + 1))
        XCTAssertEqual(try Data(contentsOf: destination), Data("old".utf8))

        try copy(source)
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
    }
}
