import SwiftUI

struct LockScreenPage: View {
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var aerial: AerialLockScreenService
    @State private var videoID: UUID?
    @State private var assetID: String?

    private var videos: [MediaItem] { library.items.filter { $0.kind == .video } }

    var body: some View {
        Form {
            Section {
                step(1, "在“屏幕保护”中添加视频并应用", done: screenSaver.isInstalled) {
                    EmptyView()
                }
                step(2, "把“屏幕保护程序启动后需要密码”设为“立即”", done: nil) {
                    Button("打开锁屏设置") { screenSaver.openLockScreenSettings() }
                }
                step(3, "屏保启动即进入锁定状态并播放你的视频", done: nil) {
                    Button("立即启动") { screenSaver.startNow() }
                        .disabled(!screenSaver.isInstalled)
                }
            } header: {
                Text("视频锁屏（推荐）")
            } footer: {
                Text("macOS 没有提供自定义锁屏视频的公开接口。这种方式用视频屏保加密码保护实现同样的效果，不修改任何系统文件。")
            }

            Section {
                if aerial.assets.isEmpty {
                    Text("未找到已下载的系统动态壁纸。请先在“系统设置 › 墙纸”中下载并选中任意一个动态墙纸（如“索诺马地平线”），然后点击刷新。")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("要替换的系统动态墙纸", selection: $assetID) {
                        Text("请选择").tag(String?.none)
                        ForEach(aerial.assets) { asset in
                            Text(asset.name + (asset.hasBackup ? "（已替换）" : "")).tag(String?.some(asset.id))
                        }
                    }
                    Picker("替换为", selection: $videoID) {
                        Text("请选择").tag(UUID?.none)
                        ForEach(videos) { Text($0.title).tag(UUID?.some($0.id)) }
                    }
                }
                if let error = aerial.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                HStack {
                    Button("刷新") { aerial.reload() }
                    Spacer()
                    if aerial.isWorking { ProgressView().controlSize(.small) }
                    if let asset = selectedAsset, asset.hasBackup {
                        Button("恢复原视频") { aerial.restore(asset) }
                    }
                    Button("替换…") {
                        guard let asset = selectedAsset, let video = library.item(videoID) else { return }
                        Task { await aerial.replace(asset, with: video) }
                    }
                    .disabled(selectedAsset == nil || videoID == nil || aerial.isWorking)
                }
            } header: {
                Text("替换系统动态墙纸（实验性）")
            } footer: {
                Text("把系统动态墙纸的视频文件换成你的视频，使真正的锁屏界面、屏保和桌面都播放它；替换后需在“系统设置 › 墙纸”中选用该动态墙纸。\(aerial.needsAdministrator ? "需要管理员密码；" : "")原文件会先备份，可随时恢复。系统更新可能使其失效或还原。")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            screenSaver.refreshStatus()
            aerial.reload()
        }
    }

    private var selectedAsset: AerialAsset? {
        aerial.assets.first { $0.id == assetID }
    }

    private func step(
        _ number: Int, _ text: String, done: Bool?, @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: done == true ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title3)
                .foregroundStyle(done == true ? Color.green : Color.secondary)
            Text(text)
            Spacer()
            action()
        }
    }
}
