import SwiftUI

struct ScreenSaverPage: View {
    @EnvironmentObject private var screenSaver: ScreenSaverService

    var body: some View {
        Form {
            Section {
                LabeledContent("屏保组件") {
                    Text(statusText).foregroundStyle(screenSaver.isInstalled ? .primary : .secondary)
                }
                if let error = screenSaver.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                HStack {
                    Button(applyTitle) { screenSaver.apply() }
                        .buttonStyle(.borderedProminent)
                        .disabled(screenSaver.playlistItems.isEmpty)
                    Button("预览") { screenSaver.startNow() }
                        .disabled(!screenSaver.isInstalled)
                    Button("打开系统屏保设置") { screenSaver.openScreenSaverSettings() }
                    Spacer()
                    if screenSaver.isInstalled {
                        Button("卸载", role: .destructive) { screenSaver.uninstall() }
                    }
                }
            } header: {
                Text("状态")
            } footer: {
                Text("首次应用后，请在“系统设置 › 屏幕保护程序”中选中 “LiveDesk”。之后修改播放列表只需再次点击应用。")
            }

            Section("播放列表") {
                if screenSaver.playlistItems.isEmpty {
                    Text("在素材库中右键点击视频，选择“加入屏保播放列表”")
                        .foregroundStyle(.secondary)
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
            }

            Section("播放选项") {
                Picker("画面缩放", selection: $screenSaver.state.options.scaling) {
                    ForEach([MediaScaling.fill, .fit, .stretch]) { Text($0.title).tag($0) }
                }
                Toggle("随机顺序", isOn: $screenSaver.state.options.shuffle)
                Toggle("静音", isOn: $screenSaver.state.options.muted)
                if !screenSaver.state.options.muted {
                    Slider(value: $screenSaver.state.options.volume, in: 0...1) { Text("音量") }
                }
                Toggle("显示时钟", isOn: $screenSaver.state.options.showClock)
            }
        }
        .formStyle(.grouped)
        .onAppear { screenSaver.refreshStatus() }
    }

    private var statusText: String {
        if !screenSaver.isInstalled { return "未安装" }
        if screenSaver.needsUpdate { return "有新版本，点击应用以更新" }
        return screenSaver.hasPendingChanges ? "已安装，有未应用的更改" : "已安装"
    }

    private var applyTitle: String {
        screenSaver.isInstalled ? "应用更改" : "安装并应用"
    }
}
