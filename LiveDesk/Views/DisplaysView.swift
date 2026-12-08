import SwiftUI

struct DisplaysView: View {
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: AppNavigator
    @EnvironmentObject private var aerial: AerialLockScreenService

    var body: some View {
        Form {
            Section {
                ForEach(wallpaper.displays) { display in
                    DisplayRow(display: display)
                }
                if wallpaper.displays.allSatisfy({ wallpaper.item(on: $0.id) == nil }) {
                    HStack {
                        Text("还没有通过 LiveDesk 设置壁纸").foregroundStyle(.secondary)
                        Spacer()
                        Button("前往素材库") { navigator.go(to: .all) }
                    }
                }
                Toggle(isOn: $settings.syncSystemWallpaper) {
                    Text("同步到系统壁纸")
                    Text(aerial.isActive
                        ? "已设置锁屏视频，系统壁纸留给锁屏使用，同步已暂停"
                        : "让调度中心和锁屏背景与桌面壁纸一致，退出 LiveDesk 后也保留画面；视频取首帧")
                }
                .disabled(aerial.isActive)
            } header: {
                Text("显示器")
            } footer: {
                Text("在素材库中选择图片或视频，点击“设为壁纸”。壁纸由 LiveDesk 自己的桌面窗口显示，在所有桌面空间生效，需要 LiveDesk 保持运行。“移除”后这台显示器恢复显示系统壁纸。")
            }

            Section {
                Toggle(isOn: $wallpaper.userPaused) {
                    Text("暂停动态壁纸")
                    Text("手动暂停所有显示器上的视频壁纸，也可以在菜单栏图标中切换")
                }
                if let reason = wallpaper.autoPauseReason {
                    LabeledContent("当前状态", value: "已自动暂停：\(reason)")
                }
                Toggle(isOn: $settings.pauseWhenCovered) {
                    Text("桌面被窗口完全遮挡时暂停")
                    Text("看不到桌面时停止播放，减少耗电和性能占用")
                }
                Toggle(isOn: $settings.pauseOnBattery) {
                    Text("使用电池时暂停")
                    Text("未接电源时停止播放，接上电源后自动恢复")
                }
                Toggle(isOn: $settings.pauseInLowPowerMode) {
                    Text("低电量模式下暂停")
                    Text("系统开启低电量模式期间停止播放")
                }
                Toggle(isOn: $settings.wallpaperMuted) {
                    Text("静音")
                    Text("关闭后视频壁纸会播放声音，可调节音量")
                }
                if !settings.wallpaperMuted {
                    Slider(value: $settings.wallpaperVolume, in: 0...1) { Text("音量") }
                }
            } header: {
                Text("动态壁纸播放")
            } footer: {
                Text("这些选项只影响视频壁纸。")
            }

            Section {
                Picker("间隔", selection: $settings.rotationMinutes) {
                    Text("关闭").tag(0)
                    Text("每 5 分钟").tag(5)
                    Text("每 15 分钟").tag(15)
                    Text("每 30 分钟").tag(30)
                    Text("每小时").tag(60)
                    Text("每天").tag(1440)
                }
                Picker("来源", selection: $settings.rotationSource) {
                    ForEach(RotationSource.allCases) { Text($0.title).tag($0) }
                }
                Button("立即切换到下一张") { wallpaper.rotate() }
            } header: {
                Text("自动轮换")
            } footer: {
                Text("按所选间隔从来源中依次切换，所有显示器会换成同一个素材。来源中没有素材时不会切换；LiveDesk 需要保持运行。")
            }
        }
        .formStyle(.grouped)
    }
}

private struct DisplayRow: View {
    let display: DisplayInfo
    @EnvironmentObject private var wallpaper: WallpaperEngine

    var body: some View {
        let item = wallpaper.item(on: display.id)
        HStack(spacing: 14) {
            Group {
                if let item {
                    ThumbnailView(item: item)
                } else {
                    Color(nsColor: .quaternaryLabelColor)
                        .overlay { Image(systemName: "display").foregroundStyle(.tertiary) }
                }
            }
            .frame(width: 128, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(display.name + (display.isMain ? "（主显示器）" : ""))
                    .font(.headline)
                Text("\(Int(display.pixelSize.width)) × \(Int(display.pixelSize.height))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.map { ($0.kind == .video ? "动态壁纸：" : "图片壁纸：") + $0.title } ?? "未设置，显示系统壁纸")
                    .font(.callout)
                    .foregroundStyle(item == nil ? .secondary : .primary)
                    .lineLimit(1)
            }
            Spacer()
            if item != nil {
                Picker("缩放", selection: scaling) {
                    ForEach(MediaScaling.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Button("移除") { wallpaper.clear(display.id) }
                    .help("关闭 LiveDesk 在这台显示器上的壁纸，恢复显示系统壁纸")
            }
        }
        .padding(.vertical, 4)
    }

    private var scaling: Binding<MediaScaling> {
        Binding(
            get: { wallpaper.assignments[display.id]?.scaling ?? .fill },
            set: { wallpaper.setScaling($0, on: display.id) })
    }
}
