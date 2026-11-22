import AppKit
import IOKit.ps

struct DisplayInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let pixelSize: CGSize
    let isMain: Bool
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Survives reconnects and reboots, unlike `CGDirectDisplayID`.
    var stableID: String {
        guard let displayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid) as String?
        else { return localizedName }
        return string
    }

    var info: DisplayInfo {
        DisplayInfo(
            id: stableID,
            name: localizedName,
            pixelSize: CGSize(width: frame.width * backingScaleFactor, height: frame.height * backingScaleFactor),
            isMain: self == NSScreen.screens.first)
    }

    static func withStableID(_ id: String) -> NSScreen? {
        screens.first { $0.stableID == id }
    }
}

enum PowerState {
    static var isOnBattery: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return (type as String) == "Battery Power"
    }
}
