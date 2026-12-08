import SwiftUI

struct LockScreenPage: View {
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var aerial: AerialLockScreenService
    @EnvironmentObject private var navigator: AppNavigator
    @State private var videoID: UUID?
    @State private var assetID: String?

    private var videos: [MediaItem] { library.items.filter { $0.kind == .video } }

    var body: some View {
        Form {
            Section {
                Label(
                    "实验性功能：会改动系统的动态墙纸文件，系统更新后可能失效或被还原。原文件会先备份，可随时恢复。",
                    systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)

                StepRow(
                    1, "选一个系统动态墙纸作为载体",
                    detail: aerial.assets.isEmpty
                        ? "还没有已下载的动态墙纸。在“系统设置 › 墙纸”中下载任意一个（如“索诺马地平线”），再点击刷新。"
                        : "锁屏播放的是这个墙纸的视频文件，替换后它原本的画面会被换掉",
                    done: selectedAsset != nil
                ) {
                    if aerial.assets.isEmpty {
                        Button("打开墙纸设置") { aerial.openWallpaperSettings() }
                    }
                    Button("刷新") { aerial.reload() }
                }
                if !aerial.assets.isEmpty {
                    Picker("动态墙纸", selection: $assetID) {
                        Text("请选择").tag(String?.none)
                        ForEach(aerial.assets) { asset in
                            Text(asset.name + (asset.hasBackup ? "（已替换）" : "")).tag(String?.some(asset.id))
                        }
                    }
                    // One carrier at a time: restore it before picking another.
                    .disabled(aerial.replaced != nil)
                }

                StepRow(2, "选择锁屏视频并替换", detail: currentVideoText, done: aerial.isActive) {
                    if aerial.isWorking { ProgressView().controlSize(.small) }
                    Button(aerial.isActive ? "更换视频" : "替换") {
                        guard let asset = selectedAsset, let video = library.item(videoID) else { return }
                        Task { await aerial.replace(asset, with: video) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedAsset == nil || videoID == nil || aerial.isWorking)
                }
                if videos.isEmpty {
                    HStack {
                        Text("素材库里还没有视频").foregroundStyle(.secondary)
                        Spacer()
                        Button("前往素材库") { navigator.go(to: .videos) }
                    }
                } else {
                    Picker("锁屏视频", selection: $videoID) {
                        Text("请选择").tag(UUID?.none)
                        ForEach(videos) { Text($0.title).tag(UUID?.some($0.id)) }
                    }
                }

                StepRow(
                    3, "在系统设置中把“\(aerial.replaced?.name ?? "该动态墙纸")”选为墙纸",
                    detail: "位置：系统设置 › 墙纸。macOS 不允许应用代为选择，只需设置一次。",
                    done: aerial.isSelectedAsWallpaper
                ) {
                    Button("打开墙纸设置") { aerial.openWallpaperSettings() }
                        .disabled(!aerial.isActive)
                }

                if let error = aerial.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if let asset = aerial.replaced {
                    HStack {
                        Text("不再需要锁屏视频时，可以恢复原来的动态墙纸").foregroundStyle(.secondary)
                        Spacer()
                        Button("恢复原墙纸") { aerial.restore(asset) }
                            .disabled(aerial.isWorking)
                    }
                }
            } header: {
                Text("锁屏视频")
            } footer: {
                Text("锁屏界面显示的是系统墙纸，所以锁屏视频占用系统墙纸的位置；桌面壁纸由 LiveDesk 自己的窗口显示。两者互不影响：在 LiveDesk 里更换桌面壁纸不会改变锁屏视频。\(aerial.needsAdministrator ? "替换时需要管理员密码。" : "")退出 LiveDesk 后，桌面会露出锁屏视频的画面。")
            }

            Section {
                StepRow(
                    1, "在“屏幕保护”中添加视频并应用",
                    detail: "需要先完成“屏幕保护”页的全部步骤",
                    done: screenSaver.isInstalled
                ) {
                    Button("前往屏幕保护") { navigator.go(to: .screenSaver) }
                }
                StepRow(
                    2, "把“屏幕保护程序启动后需要密码”设为“立即”",
                    detail: "这一项在系统设置里，LiveDesk 无法读取它是否已设置"
                ) {
                    Button("打开锁屏设置") { screenSaver.openLockScreenSettings() }
                }
                StepRow(
                    3, "屏保启动时播放视频，并要求密码才能回到桌面",
                    detail: "点击“立即启动”可以马上试一次"
                ) {
                    Button("立即启动") { screenSaver.startNow() }
                        .disabled(!screenSaver.isInstalled)
                }
            } header: {
                Text("备选：用屏保代替（不改动系统文件）")
            } footer: {
                Text("这种方式播放的是屏保播放列表里的视频，而且只在屏幕保护程序运行时出现：空闲超时、触发角或点击“立即启动”。直接锁定屏幕时 macOS 不会启动屏保，动一下鼠标也会退回密码界面。")
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onChange(of: aerial.replaced?.id) { _, id in
            if let id { assetID = id }
        }
        .onChange(of: navigator.lockScreenCandidate) { takeCandidate() }
    }

    private var selectedAsset: AerialAsset? {
        aerial.assets.first { $0.id == assetID }
    }

    private var currentVideoText: String {
        guard let asset = aerial.replaced else { return "尚未替换" }
        let title = library.item(aerial.videoID(in: asset))?.title
        return "当前锁屏视频：" + (title ?? "自定义视频")
    }

    private func refresh() {
        screenSaver.refreshStatus()
        aerial.reload()
        if let asset = aerial.replaced {
            assetID = asset.id
            if videoID == nil { videoID = aerial.videoID(in: asset) }
        }
        takeCandidate()
    }

    private func takeCandidate() {
        guard let candidate = navigator.lockScreenCandidate else { return }
        videoID = candidate
        navigator.lockScreenCandidate = nil
    }
}
