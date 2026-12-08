import SwiftUI

/// A short confirmation shown at the bottom of the main window after an action.
struct AppNotice: Equatable {
    var message: String
    var actionTitle: String?
    var destination: SidebarSection?
    /// Something still needs the user's attention, as opposed to a plain confirmation.
    var isProblem = false

    static func wallpaperApplied(_ item: MediaItem, on displayName: String? = nil) -> AppNotice {
        let target = displayName.map { "“\($0)”的" } ?? ""
        let kind = item.kind == .video ? "动态壁纸" : "图片壁纸"
        return AppNotice(
            message: "已设为\(target)\(kind)。壁纸由 LiveDesk 显示，需要它保持运行，关闭窗口后它仍留在菜单栏。",
            actionTitle: "查看桌面壁纸", destination: .displays)
    }

    static func playlistChanged(added: Bool, needsApply: Bool) -> AppNotice {
        let change = added ? "已加入屏保播放列表。" : "已从屏保播放列表移除。"
        guard needsApply else { return AppNotice(message: change) }
        return AppNotice(
            message: change + "到“屏幕保护”页点击应用后才会生效。",
            actionTitle: "前往屏幕保护", destination: .screenSaver)
    }

    static func screenSaverSet(count: Int, error: String?, isSelected: Bool?) -> AppNotice {
        if let error {
            return AppNotice(
                message: "屏保设置失败：\(error)", actionTitle: "前往屏幕保护", destination: .screenSaver,
                isProblem: true)
        }
        let done = count > 1 ? "已把 \(count) 个视频设为屏保。" : "已设为屏保。"
        guard isSelected == false else { return AppNotice(message: done) }
        return AppNotice(
            message: done + "还需要在系统设置中选中 “LiveDesk” 屏保才会播放。",
            actionTitle: "前往屏幕保护", destination: .screenSaver, isProblem: true)
    }

    static let lockScreenNeedsSetup = AppNotice(
        message: "锁屏视频需要先选一个系统动态墙纸作为载体。视频已在下方选好，请完成这里的步骤。", isProblem: true)

    static func lockScreenVideoSet(error: String?, carrier: String, isSelected: Bool?) -> AppNotice {
        if let error {
            return AppNotice(
                message: "锁屏视频设置失败：\(error)", actionTitle: "前往锁屏", destination: .lockScreen,
                isProblem: true)
        }
        guard isSelected == false else { return AppNotice(message: "已设为锁屏视频。") }
        return AppNotice(
            message: "已设为锁屏视频。还需要在系统设置中把“\(carrier)”选为墙纸，锁屏才会播放。",
            actionTitle: "前往锁屏", destination: .lockScreen, isProblem: true)
    }
}

@MainActor
final class AppNavigator: ObservableObject {
    static let welcomeSeenKey = "hasSeenWelcome"

    @Published var section: SidebarSection? = .all
    @Published var isWelcomeShown: Bool {
        didSet { if !isWelcomeShown { defaults.set(true, forKey: Self.welcomeSeenKey) } }
    }
    @Published private(set) var notice: AppNotice?
    /// A video picked elsewhere for the lock screen page to preselect.
    @Published var lockScreenCandidate: UUID?

    private let defaults: UserDefaults
    private var dismissal: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isWelcomeShown = !defaults.bool(forKey: Self.welcomeSeenKey)
    }

    func go(to section: SidebarSection) {
        self.section = section
        dismissNotice()
    }

    func show(_ notice: AppNotice) {
        dismissal?.cancel()
        self.notice = notice
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func dismissNotice() {
        dismissal?.cancel()
        notice = nil
    }
}

struct NoticeBanner: View {
    let notice: AppNotice
    @EnvironmentObject private var navigator: AppNavigator

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isProblem ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isProblem ? .orange : .green)
            Text(notice.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let title = notice.actionTitle, let destination = notice.destination {
                Button(title) { navigator.go(to: destination) }
            }
            Button { navigator.dismissNotice() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 620)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .padding(16)
    }
}

/// A numbered step that turns into a green check mark once `done` is true.
struct StepRow<Action: View>: View {
    let number: Int
    let title: String
    var detail: String?
    var done: Bool?
    let action: Action

    init(
        _ number: Int, _ title: String, detail: String? = nil, done: Bool? = nil,
        @ViewBuilder action: () -> Action = { EmptyView() }
    ) {
        self.number = number
        self.title = title
        self.detail = detail
        self.done = done
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: done == true ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title3)
                .foregroundStyle(done == true ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            action
        }
    }
}

/// Opens the main window with the welcome guide on top.
struct GuideButton: View {
    @EnvironmentObject private var navigator: AppNavigator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("使用指南") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            navigator.isWelcomeShown = true
        }
    }
}

struct WelcomeView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("欢迎使用 LiveDesk").font(.title.bold())
                Text("先把图片和视频导入素材库，再分别用到桌面、屏保和锁屏上，三者互相独立。")
                    .foregroundStyle(.secondary)
            }

            topic(
                "square.and.arrow.down", "导入素材",
                "把图片或视频拖进窗口，或点击右上角的“＋”。文件会复制到 LiveDesk 的素材库，原文件不受影响。")
            topic(
                "display.2", "桌面壁纸",
                "选中素材后点击“设为壁纸”。图片和视频都由 LiveDesk 显示在桌面上，需要它保持运行，关闭窗口后它仍留在菜单栏。")
            topic(
                "sparkles.tv", "屏幕保护",
                "把视频加入屏保播放列表，到“屏幕保护”页点击应用，再在系统设置里选中 LiveDesk。最后一步只需做一次。")
            topic(
                "lock.display", "锁屏",
                "在“锁屏”页单独选一个视频，让锁屏界面播放它。它和桌面壁纸、屏保各用各的素材，互不影响。")

            HStack {
                Text("可随时从菜单栏图标或“帮助”菜单的“使用指南”再次打开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("开始使用") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 540)
    }

    private func topic(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
