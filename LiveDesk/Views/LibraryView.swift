import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let section: SidebarSection

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @State private var selection: UUID?
    @State private var pendingDeletion: MediaItem?
    @State private var search = ""
    @State private var isImporterShown = false
    @State private var isDropTargeted = false
    @State private var skipped: [String] = []
    @State private var showInspector = true

    private var items: [MediaItem] {
        let filter = section.libraryFilter ?? { _ in true }
        return library.items.filter { item in
            filter(item) && (search.isEmpty || item.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        Group {
            if library.items.isEmpty {
                ContentUnavailableView {
                    Label("还没有素材", systemImage: "photo.on.rectangle.angled")
                } description: {
                    Text("把图片或视频拖到这里，或点击“导入”")
                } actions: {
                    Button("导入…") { isImporterShown = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if items.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 300), spacing: 16)], spacing: 16) {
                        ForEach(items) { item in
                            MediaCard(item: item, isSelected: selection == item.id)
                                .onTapGesture { selection = item.id }
                                .contextMenu { MediaActions(item: item) { pendingDeletion = item } }
                        }
                    }
                    .padding(20)
                }
                .safeAreaInset(edge: .top, spacing: 0) { LibraryHint() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            importFiles(urls)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .searchable(text: $search, prompt: "搜索素材")
        .toolbar {
            ToolbarItemGroup {
                if library.isImporting { ProgressView().controlSize(.small) }
                Button { isImporterShown = true } label: { Label("导入", systemImage: "plus") }
                    .help("导入图片或视频")
                Button { showInspector.toggle() } label: { Label("检查器", systemImage: "sidebar.trailing") }
                    .help("显示或隐藏详情")
            }
        }
        .inspector(isPresented: $showInspector) {
            Group {
                if let item = library.item(selection) {
                    MediaInspector(item: item) { pendingDeletion = item }
                } else {
                    Text("选择一个素材，在这里预览、设为壁纸或加入屏保")
                        .multilineTextAlignment(.center)
                        .padding()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .fileImporter(
            isPresented: $isImporterShown, allowedContentTypes: [.image, .movie, .folder],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
        .alert("部分文件未导入", isPresented: .constant(!skipped.isEmpty)) {
            Button("好") { skipped = [] }
        } message: {
            Text("以下文件不是图片或视频，或无法读取：\n" + skipped.prefix(8).joined(separator: "\n"))
        }
        .confirmationDialog(
            "删除“\(pendingDeletion?.title ?? "")”？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { item in
            Button("删除", role: .destructive) { library.remove(item.id) }
        } message: { item in
            Text(deletionWarning(item))
        }
    }

    private func deletionWarning(_ item: MediaItem) -> String {
        var text = "素材会从 LiveDesk 素材库中删除，导入前的原始文件不受影响。"
        if wallpaper.isInUse(item.id) { text += "它正在用作壁纸，删除后对应的显示器不再由 LiveDesk 管理。" }
        if screenSaver.contains(item.id) { text += "它也会从屏保播放列表中移除。" }
        return text
    }

    private func importFiles(_ urls: [URL]) {
        Task { skipped = await library.importFiles(urls) }
    }
}

struct ThumbnailView: View {
    let item: MediaItem
    @State private var image: NSImage?

    var body: some View {
        Color(nsColor: .quaternaryLabelColor)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: item.kind == .video ? "film" : "photo")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: item.id) { image = await Thumbnailer.shared.thumbnail(for: item) }
    }
}

struct MediaCard: View {
    let item: MediaItem
    let isSelected: Bool

    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var screenSaver: ScreenSaverService

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ThumbnailView(item: item)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .bottomTrailing) {
                    if let duration = item.durationText {
                        Text(duration)
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        if wallpaper.isInUse(item.id) { Badge(symbol: "display", help: "正在用作壁纸") }
                        if screenSaver.contains(item.id) { Badge(symbol: "sparkles.tv", help: "在屏保播放列表中") }
                        if item.isFavorite { Badge(symbol: "star.fill", help: "已收藏") }
                    }
                    .padding(6)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                }
            Text(item.title)
                .font(.callout)
                .lineLimit(1)
            Text(item.resolutionText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// Explains how to act on a media item and what the card badges mean.
private struct LibraryHint: View {
    var body: some View {
        HStack(spacing: 14) {
            Text("选中素材后在右侧面板设为壁纸或加入屏保，也可以右键点击素材。")
            Spacer(minLength: 0)
            legend("display", "用作壁纸")
            legend("sparkles.tv", "在屏保列表")
            legend("star.fill", "已收藏")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func legend(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon)
    }
}

private struct Badge: View {
    let symbol: String
    let help: String

    var body: some View {
        Image(systemName: symbol)
            .font(.caption2)
            .padding(4)
            .background(.ultraThinMaterial, in: Circle())
            .help(help)
    }
}

/// Shared by the context menu and the inspector.
struct MediaActions: View {
    let item: MediaItem
    let requestDeletion: () -> Void

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @EnvironmentObject private var aerial: AerialLockScreenService
    @EnvironmentObject private var navigator: AppNavigator

    private var commands: MediaCommands {
        MediaCommands(wallpaper: wallpaper, screenSaver: screenSaver, aerial: aerial, navigator: navigator)
    }

    var body: some View {
        Button(wallpaper.displays.count > 1 ? "设为所有显示器的壁纸" : "设为壁纸") { commands.setWallpaper(item) }
        if wallpaper.displays.count > 1 {
            Menu("设为指定显示器的壁纸") {
                ForEach(wallpaper.displays) { display in
                    Button(display.name) { commands.setWallpaper(item, on: display) }
                }
            }
        }
        if item.kind == .video {
            Button(screenSaver.contains(item.id) ? "从屏保播放列表移除" : "加入屏保播放列表") {
                commands.togglePlaylist(item)
            }
            Button("设为锁屏视频") { Task { await commands.setLockScreenVideo(item) } }
        }
        Divider()
        Button(item.isFavorite ? "取消收藏" : "收藏") { library.toggleFavorite(item.id) }
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
        Divider()
        Button("从素材库删除…", role: .destructive, action: requestDeletion)
    }
}

struct MediaInspector: View {
    let item: MediaItem
    let requestDeletion: () -> Void

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @EnvironmentObject private var aerial: AerialLockScreenService
    @EnvironmentObject private var navigator: AppNavigator
    @State private var title = ""

    private var commands: MediaCommands {
        MediaCommands(wallpaper: wallpaper, screenSaver: screenSaver, aerial: aerial, navigator: navigator)
    }

    private var wallpaperNote: String {
        let scope = wallpaper.displays.count > 1 ? "应用到所有显示器。" : ""
        return scope + "壁纸由 LiveDesk 显示，需要它保持运行；不影响锁屏视频和屏保。"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Group {
                    if item.kind == .video {
                        LoopingPreview(url: item.fileURL)
                    } else {
                        ThumbnailView(item: item)
                    }
                }
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                TextField("名称", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { library.rename(item.id, to: title) }
                    .help("修改名称后按回车保存")

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    infoRow("类型", item.kind == .video ? "视频" : "图片")
                    infoRow("分辨率", item.resolutionText)
                    if let duration = item.durationText { infoRow("时长", duration) }
                    infoRow("大小", item.fileSizeText)
                }
                .font(.callout)

                Divider()

                Button {
                    commands.setWallpaper(item)
                } label: {
                    Label("设为壁纸", systemImage: "display").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                note(wallpaperNote)

                if wallpaper.displays.count > 1 {
                    Menu {
                        ForEach(wallpaper.displays) { display in
                            Button(display.name) { commands.setWallpaper(item, on: display) }
                        }
                    } label: {
                        Label("仅设到某个显示器", systemImage: "display.2")
                    }
                }

                if item.kind == .video {
                    Button {
                        commands.togglePlaylist(item)
                    } label: {
                        Label(
                            screenSaver.contains(item.id) ? "从屏保播放列表移除" : "加入屏保播放列表",
                            systemImage: "sparkles.tv"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    note("更改播放列表后，到“屏幕保护”页点击应用才会生效。")

                    Button {
                        Task { await commands.setLockScreenVideo(item) }
                    } label: {
                        Label("设为锁屏视频", systemImage: "lock.display").frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .disabled(aerial.isWorking)
                    note("替换锁屏界面播放的视频，需要转码，稍等片刻；不影响桌面壁纸和屏保。")
                } else {
                    note("只有视频可以用作屏保和锁屏视频。")
                }

                HStack {
                    Button {
                        library.toggleFavorite(item.id)
                    } label: {
                        Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "star.fill" : "star")
                    }
                    Spacer()
                    Button(role: .destructive, action: requestDeletion) {
                        Label("删除…", systemImage: "trash")
                    }
                }
            }
            .padding(16)
        }
        .onAppear { title = item.title }
        .onChange(of: item.id) { title = item.title }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }
}

/// Muted, looping inline player without transport controls.
struct LoopingPreview: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        var url: URL?

        func load(_ url: URL) {
            guard url != self.url else { return }
            self.url = url
            looper = nil
            player.removeAllItems()
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            player.play()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        context.coordinator.player.isMuted = true
        context.coordinator.player.preventsDisplaySleepDuringVideoPlayback = false
        view.player = context.coordinator.player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        context.coordinator.load(url)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.player.pause()
        coordinator.looper = nil
    }
}
