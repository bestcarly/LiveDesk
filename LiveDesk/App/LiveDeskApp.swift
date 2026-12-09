import SwiftUI

@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let settings = AppSettings()
    let library = LibraryStore()
    let wallpaper: WallpaperEngine
    let screenSaver: ScreenSaverService
    let aerial = AerialLockScreenService()
    let navigator = AppNavigator()

    var commands: MediaCommands {
        MediaCommands(wallpaper: wallpaper, screenSaver: screenSaver, aerial: aerial, navigator: navigator)
    }

    private init() {
        wallpaper = WallpaperEngine(library: library, settings: settings, aerial: aerial)
        screenSaver = ScreenSaverService(library: library)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var services: FinderServices?
    private var windowObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Wallpapers must come up at login even when no window is opened.
        let services = FinderServices(env: AppEnvironment.shared)
        self.services = services
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        let center = NotificationCenter.default
        windowObservers = [
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateDockIcon() }
            },
            // The window still counts as visible while it is closing, so look once it is gone.
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.updateDockIcon() }
            },
        ]
    }

    /// The Dock icon is there only while a regular window is open. With none, the app keeps
    /// running from the menu bar; the wallpaper panels and the menu bar item do not count.
    private func updateDockIcon() {
        let hasWindow = NSApp.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel)
        }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if hasWindow { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct LiveDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let env = AppEnvironment.shared

    var body: some Scene {
        Window("LiveDesk", id: "main") {
            MainView()
                .withEnvironment(env)
                .frame(minWidth: 860, minHeight: 540)
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .help) {
                GuideButton().environmentObject(env.navigator)
            }
        }

        MenuBarExtra("LiveDesk", systemImage: "play.display") {
            MenuBarContent()
                .withEnvironment(env)
        }

        Settings {
            SettingsView()
                .withEnvironment(env)
        }
    }
}

extension View {
    @MainActor
    func withEnvironment(_ env: AppEnvironment) -> some View {
        self.environmentObject(env.settings)
            .environmentObject(env.library)
            .environmentObject(env.wallpaper)
            .environmentObject(env.screenSaver)
            .environmentObject(env.aerial)
            .environmentObject(env.navigator)
    }
}
