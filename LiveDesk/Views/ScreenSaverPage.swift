import SwiftUI

struct ScreenSaverPage: View {
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @EnvironmentObject private var navigator: AppNavigator

    var body: some View {
        Form {
            Section {
                StepRow(
                    1, "把视频加入播放列表",
                    detail: "在素材库选中视频，点击“加入屏保播放列表”",
                    done: !screenSaver.playlistItems.isEmpty
                ) {
                    Button("前往素材库") { navigator.go(to: .videos) }
                }
                StepRow(2, "安装屏保组件并应用播放列表", detail: statusText, done: isApplied) {
                    Button(applyTitle) { screenSaver.apply() }
                        .buttonStyle(.borderedProminent)
                        .disabled(screenSaver.playlistItems.isEmpty && !screenSaver.hasPendingChanges)
                }
                StepRow(
                    3, "在系统设置中选中 “LiveDesk”",
                    detail: "\(selectionPath)（macOS 不允许应用代为选择，只需设置一次）",
                    done: screenSaver.isSelectedInSystem
                ) {
                    Button("打开系统屏保设置") { screenSaver.openScreenSaverSettings() }
                }
                if screenSaver.isInstalled, screenSaver.hasPendingChanges || screenSaver.needsUpdate {
                    Label("有未应用的更改，点击“应用更改”后屏保才会更新", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                }
                if let error = screenSaver.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                HStack {
                    Button("预览") { screenSaver.startNow() }
                        .disabled(!screenSaver.isInstalled)
                    Spacer()
                    if screenSaver.isInstalled {
                        Button("卸载", role: .destructive) { screenSaver.uninstall() }
                            .help("移除屏保组件和已发布给屏保的视频，素材库不受影响")
                    }
                }
            } header: {
                Text("使用步骤")
            } footer: {
                Text(stepsFooter)
            }

            Section {
                if screenSaver.playlistItems.isEmpty {
                    HStack {
                        Text("播放列表是空的。只有视频可以用作屏保。")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("前往素材库") { navigator.go(to: .videos) }
                    }
                } else {
                    List {
                        ForEach(screenSaver.playlistItems) { item in
                            HStack(spacing: 10) {
                                ThumbnailView(item: item)
                                    .frame(width: 64, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                VStack(alignment: .leading) {
                                    Text(item.title).lineLimit(1)
                                    Text([item.resolutionText, item.durationText].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    screenSaver.toggle(item)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("从播放列表移除")
                            }
                        }
                        .onMove { screenSaver.state.playlist.move(fromOffsets: $0, toOffset: $1) }
                    }
                }
            } header: {
                Text("播放列表")
            } footer: {
                Text("屏保按列表顺序循环播放，拖动可以调整顺序。")
            }

            Section {
                Picker("画面缩放", selection: $screenSaver.state.options.scaling) {
                    ForEach([MediaScaling.fill, .fit, .stretch]) { Text($0.title).tag($0) }
                }
                Toggle("随机顺序", isOn: $screenSaver.state.options.shuffle)
                Toggle("静音", isOn: $screenSaver.state.options.muted)
                if !screenSaver.state.options.muted {
                    Slider(value: $screenSaver.state.options.volume, in: 0...1) { Text("音量") }
                }
                Toggle("显示时钟", isOn: $screenSaver.state.options.showClock)
            } header: {
                Text("播放选项")
            } footer: {
                Text("修改播放列表或选项后，需要点击“应用更改”才会生效。")
            }
        }
        .formStyle(.grouped)
        .onAppear { screenSaver.refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenSaver.refreshStatus()
        }
    }

    private var statusText: String {
        if !screenSaver.isInstalled { return "未安装" }
        if screenSaver.needsUpdate { return "有新版本，点击应用以更新" }
        return screenSaver.hasPendingChanges ? "已安装，有未应用的更改" : "已安装"
    }

    private var isApplied: Bool {
        screenSaver.isInstalled && !screenSaver.needsUpdate && !screenSaver.hasPendingChanges
    }

    private var stepsFooter: String {
        var text = "完成这三步后，之后修改播放列表或选项只需再次点击“应用更改”。"
        if screenSaver.isSelectedInSystem != true {
            text += "“预览”启动的是系统当前选用的屏保，选中 LiveDesk 之后才会播放你的视频。"
        }
        return text
    }

    private var selectionPath: String {
        ScreenSaverService.saverSettingsLiveInWallpaperPane
            ? "系统设置 › 墙纸 › 屏幕保护程序…"
            : "系统设置 › 屏幕保护程序"
    }

    private var applyTitle: String {
        screenSaver.isInstalled ? "应用更改" : "安装并应用"
    }
}
