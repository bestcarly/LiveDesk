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

    private func makePNG(named name: String, color: NSColor = .systemBlue) throws -> URL {
        let image = NSImage(size: NSSize(width: 8, height: 4), flipped: false) { rect in
            color.setFill()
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

    func testImportReusesAFileThatIsAlreadyInTheLibrary() async throws {
        let source = try makePNG(named: "sky.png")
        let store = LibraryStore()
        let first = await store.importReusingExisting([source, root.appendingPathComponent("notes.txt")])
        let second = await store.importReusingExisting([source])

        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.map(\.id), first.map(\.id))
        XCTAssertEqual(store.items.count, 1)
    }

    func testFinderImportKeepsDifferentFilesWithTheSameNameAndSize() async throws {
        let first = try makePNG(named: "sky.png")
        let firstBytes = try Data(contentsOf: first)
        let second = try makePNG(named: "sky.png", color: .systemRed)
        var secondBytes = try Data(contentsOf: second)
        XCTAssertNotEqual(firstBytes, secondBytes)
        let size = max(firstBytes.count, secondBytes.count)
        let firstURL = root.appendingPathComponent("first/sky.png")
        let secondURL = root.appendingPathComponent("second/sky.png")
        try FileManager.default.createDirectory(at: firstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (firstBytes + Data(repeating: 0, count: size - firstBytes.count)).write(to: firstURL)
        secondBytes.append(contentsOf: repeatElement(0, count: size - secondBytes.count))
        try secondBytes.write(to: secondURL)

        let store = LibraryStore()
        let firstImport = await store.importReusingExisting([firstURL])
        let secondImport = await store.importReusingExisting([secondURL])
        let original = try XCTUnwrap(firstImport.first)
        let imported = try XCTUnwrap(secondImport.first)
        XCTAssertNotEqual(original.id, imported.id)
        XCTAssertEqual(store.items.count, 2)
    }

    func testImportRejectsUndecodableMediaAndRemovesCopies() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let image = root.appendingPathComponent("broken.png")
        let video = root.appendingPathComponent("broken.mov")
        try Data("not an image".utf8).write(to: image)
        try Data("not a movie".utf8).write(to: video)
        let store = LibraryStore()

        let skipped = await store.importFiles([image, video])
        XCTAssertEqual(skipped, ["broken.png", "broken.mov"])
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: AppPaths.library.path), [])
    }

    func testSaverInstallPreservesExistingBundleWhenStagingFails() throws {
        let fm = FileManager.default
        let destination = root.appendingPathComponent("Screen Savers/LiveDesk.saver")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let old = destination.appendingPathComponent("old")
        try Data("original".utf8).write(to: old)
        let source = root.appendingPathComponent("missing.saver")

        XCTAssertThrowsError(try ScreenSaverService.installBundle(from: source, to: destination))
        XCTAssertEqual(try Data(contentsOf: old), Data("original".utf8))
        let contents = try fm.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        XCTAssertEqual(contents, ["LiveDesk.saver"])
    }

    func testSaverInstallReplacesBundleAfterStaging() throws {
        let fm = FileManager.default
        let source = root.appendingPathComponent("source.saver")
        let destination = root.appendingPathComponent("Screen Savers/LiveDesk.saver")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: source.appendingPathComponent("contents"))
        try Data("old".utf8).write(to: destination.appendingPathComponent("contents"))

        try ScreenSaverService.installBundle(from: source, to: destination)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("contents")), Data("new".utf8))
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

    func testWelcomeIsShownUntilDismissedOnce() throws {
        let suite = "LiveDeskTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppNavigator(defaults: defaults)
        XCTAssertTrue(first.isWelcomeShown)
        XCTAssertTrue(AppNavigator(defaults: defaults).isWelcomeShown)

        first.isWelcomeShown = false
        XCTAssertFalse(AppNavigator(defaults: defaults).isWelcomeShown)
    }

    func testNavigatingDismissesTheNotice() {
        let navigator = AppNavigator(defaults: UserDefaults(suiteName: "LiveDeskTests-\(UUID().uuidString)")!)
        navigator.show(.playlistChanged(added: true, needsApply: true))
        XCTAssertEqual(navigator.notice?.destination, .screenSaver)

        navigator.go(to: .screenSaver)
        XCTAssertEqual(navigator.section, .screenSaver)
        XCTAssertNil(navigator.notice)
    }

    func testNoticesOnlyPointToAPageWhenThereIsSomethingToDo() {
        XCTAssertNil(AppNotice.playlistChanged(added: false, needsApply: false).destination)
        XCTAssertEqual(AppNotice.playlistChanged(added: false, needsApply: true).destination, .screenSaver)

        let video = MediaItem(id: UUID(), title: "v", kind: .video, fileName: "v.mp4", addedAt: Date())
        let image = MediaItem(id: UUID(), title: "i", kind: .image, fileName: "i.png", addedAt: Date())
        XCTAssertTrue(AppNotice.wallpaperApplied(video).message.contains("动态壁纸"))
        XCTAssertTrue(AppNotice.wallpaperApplied(image, on: "外接屏").message.contains("“外接屏”的图片壁纸"))
    }

    func testQuickActionNoticesAskForAttentionOnlyWhenAStepIsLeft() {
        XCTAssertFalse(AppNotice.screenSaverSet(count: 1, error: nil, isSelected: true).isProblem)
        XCTAssertFalse(AppNotice.screenSaverSet(count: 1, error: nil, isSelected: nil).isProblem)
        XCTAssertEqual(AppNotice.screenSaverSet(count: 2, error: nil, isSelected: false).destination, .screenSaver)
        XCTAssertTrue(AppNotice.screenSaverSet(count: 1, error: "x", isSelected: true).isProblem)

        XCTAssertFalse(AppNotice.lockScreenVideoSet(error: nil, carrier: "Dubai", isSelected: true).isProblem)
        let pending = AppNotice.lockScreenVideoSet(error: nil, carrier: "Dubai", isSelected: false)
        XCTAssertTrue(pending.isProblem)
        XCTAssertTrue(pending.message.contains("Dubai"))
    }

    func testAerialSelectionIsFoundOnlyAmongDesktopChoices() throws {
        let id = "00BA71CD-2C54-415A-A68A-8358E677D750"
        func choice(_ configuration: [String: Any]) throws -> [String: Any] {
            let data = try PropertyListSerialization.data(fromPropertyList: configuration, format: .binary, options: 0)
            return ["Content": ["Choices": [["Configuration": data, "Provider": "x"]]]]
        }
        let image = try choice(["type": "imageFile"])
        let aerial = try choice(["assetID": id])

        XCTAssertNil(AerialLockScreenService.isSelected(id, inWallpaperIndex: [String: Any]()))
        XCTAssertEqual(
            AerialLockScreenService.isSelected(id, inWallpaperIndex: ["Displays": ["A": ["Desktop": image]]]), false)
        // The same aerial used as the screen saver does not put it on the lock screen.
        XCTAssertEqual(
            AerialLockScreenService.isSelected(
                id, inWallpaperIndex: ["Displays": ["A": ["Desktop": image, "Idle": aerial]]]), false)
        XCTAssertEqual(
            AerialLockScreenService.isSelected(
                id, inWallpaperIndex: ["Spaces": ["S": ["Default": ["Desktop": aerial]]]]), true)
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
