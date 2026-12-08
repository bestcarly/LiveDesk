import SwiftUI

enum SidebarSection: Hashable {
    case all, videos, images, favorites
    case displays, screenSaver, lockScreen

    var libraryFilter: ((MediaItem) -> Bool)? {
        switch self {
        case .all: return { _ in true }
        case .videos: return { $0.kind == .video }
        case .images: return { $0.kind == .image }
        case .favorites: return { $0.isFavorite }
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .all: return "全部素材"
        case .videos: return "视频"
        case .images: return "图片"
        case .favorites: return "收藏"
        case .displays: return "桌面壁纸"
        case .screenSaver: return "屏幕保护"
        case .lockScreen: return "锁屏"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .videos: return "film"
        case .images: return "photo"
        case .favorites: return "star"
        case .displays: return "display.2"
        case .screenSaver: return "sparkles.tv"
        case .lockScreen: return "lock.display"
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var navigator: AppNavigator

    var body: some View {
        NavigationSplitView {
            List(selection: $navigator.section) {
                Section("素材库") {
                    ForEach([SidebarSection.all, .videos, .images, .favorites], id: \.self, content: row)
                }
                Section("应用到") {
                    ForEach([SidebarSection.displays, .screenSaver, .lockScreen], id: \.self, content: row)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            let current = navigator.section ?? .all
            Group {
                switch current {
                case .displays: DisplaysView()
                case .screenSaver: ScreenSaverPage()
                case .lockScreen: LockScreenPage()
                default: LibraryView(section: current)
                }
            }
            .navigationTitle(current.title)
        }
        .overlay(alignment: .bottom) {
            if let notice = navigator.notice {
                NoticeBanner(notice: notice)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: navigator.notice)
        .sheet(isPresented: $navigator.isWelcomeShown) { WelcomeView() }
    }

    private func row(_ section: SidebarSection) -> some View {
        Label(section.title, systemImage: section.symbol).tag(section)
    }
}

struct MenuBarContent: View {
    @EnvironmentObject private var wallpaper: WallpaperEngine
    @EnvironmentObject private var screenSaver: ScreenSaverService
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("打开 LiveDesk") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        if let reason = wallpaper.autoPauseReason {
            Text("动态壁纸已暂停：\(reason)")
        }
        Toggle("暂停动态壁纸", isOn: $wallpaper.userPaused)
        Button("下一张壁纸") { wallpaper.rotate() }
        Button("立即启动屏保") { screenSaver.startNow() }
        Divider()
        GuideButton()
        SettingsLink { Text("设置…") }
        Button("退出 LiveDesk") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
