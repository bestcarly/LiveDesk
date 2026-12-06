import SwiftUI

struct DisplaysView: View {
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ForEach(wallpaper.displays) { display in
                    DisplayRow(display: display)
                }
            } header: {
                Text("显示器")
            } footer: {
                Text("在素材库中选择图片或视频，点击“设为壁纸”。图片壁纸只作用于当前桌面空间，这是系统接口的限制。")
            }

            Section("动态壁纸播放") {
                Toggle("暂停动态壁纸", isOn: $wallpaper.userPaused)
                if let reason = wallpaper.autoPauseReason {
                    LabeledContent("当前状态", value: "已自动暂停：\(reason)")
                }
                Toggle("桌面被窗口完全遮挡时暂停", isOn: $settings.pauseWhenCovered)
                Toggle("使用电池时暂停", isOn: $settings.pauseOnBattery)
                Toggle("低电量模式下暂停", isOn: $settings.pauseInLowPowerMode)
                Toggle("静音", isOn: $settings.wallpaperMuted)
                if !settings.wallpaperMuted {
                    Slider(value: $settings.wallpaperVolume, in: 0...1) { Text("音量") }
                }
                Toggle("把视频首帧同步为系统壁纸", isOn: $settings.syncSystemWallpaper)
                    .help("让调度中心、锁屏背景与动态壁纸保持一致")
            }

            Section("自动轮换") {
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
                Text(item.map { ($0.kind == .video ? "动态壁纸：" : "图片壁纸：") + $0.title } ?? "未由 LiveDesk 管理")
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
