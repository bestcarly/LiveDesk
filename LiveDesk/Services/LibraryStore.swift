import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var isImporting = false

    init() {
        items = JSONFile.read([MediaItem].self, from: AppPaths.libraryIndex) ?? []
        items.removeAll { !FileManager.default.fileExists(atPath: $0.fileURL.path) }
    }

    func item(_ id: UUID?) -> MediaItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    /// Copies the files into the library. Returns the names of files that were skipped.
    @discardableResult
    func importFiles(_ urls: [URL]) async -> [String] {
        isImporting = true
        defer { isImporting = false }
        var skipped: [String] = []

        for source in Self.expand(urls) {
            guard let kind = MediaProbe.kind(of: source) else {
                skipped.append(source.lastPathComponent)
                continue
            }
            let id = UUID()
            let fileName = "\(id.uuidString).\(source.pathExtension.lowercased())"
            let destination = AppPaths.library.appendingPathComponent(fileName)
            let copied = await Task.detached(priority: .userInitiated) {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                return (try? FileManager.default.copyItem(at: source, to: destination)) != nil
            }.value
            guard copied else {
                skipped.append(source.lastPathComponent)
                continue
            }
            guard let metadata = await MediaProbe.metadata(of: destination, kind: kind) else {
                try? FileManager.default.removeItem(at: destination)
                skipped.append(source.lastPathComponent)
                continue
            }
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            items.insert(
                MediaItem(
                    id: id,
                    title: source.deletingPathExtension().lastPathComponent,
                    kind: kind,
                    fileName: fileName,
                    addedAt: Date(),
                    pixelWidth: metadata.width,
                    pixelHeight: metadata.height,
                    duration: metadata.duration,
                    fileSize: Int64(size)),
                at: 0)
            save()
        }
        return skipped
    }

    /// Imports the files and returns their items. An identical file already in the library
    /// is not copied again, so repeating a Finder action leaves no duplicates.
    func importReusingExisting(_ urls: [URL]) async -> [MediaItem] {
        var result: [MediaItem] = []
        for url in urls {
            guard let kind = MediaProbe.kind(of: url) else { continue }
            let title = url.deletingPathExtension().lastPathComponent
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            if let existing = items.first(where: {
                $0.kind == kind && $0.title == title && size.map(Int64.init) == $0.fileSize
                    && FileManager.default.contentsEqual(atPath: url.path, andPath: $0.fileURL.path)
            }) {
                result.append(existing)
                continue
            }
            let known = Set(items.map(\.id))
            await importFiles([url])
            if let added = items.first(where: { !known.contains($0.id) }) { result.append(added) }
        }
        return result
    }

    func remove(_ id: UUID) {
        guard let item = item(id) else { return }
        try? FileManager.default.removeItem(at: item.fileURL)
        Thumbnailer.shared.forget(id)
        items.removeAll { $0.id == id }
        save()
    }

    func toggleFavorite(_ id: UUID) {
        update(id) { $0.isFavorite.toggle() }
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.title = trimmed }
    }

    private func update(_ id: UUID, _ change: (inout MediaItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        save()
    }

    private func save() {
        try? JSONFile.write(items, to: AppPaths.libraryIndex)
    }

    /// Folders are imported one level deep.
    private static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { return [url] }
            let children = try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            return (children ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }
}
