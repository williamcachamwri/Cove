import AppKit
import Contacts
import EventKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared geometry

enum CoveRadius {
    static let ornament: CGFloat = 4
    static let tile: CGFloat = 8
    static let controlXS: CGFloat = 5
    static let controlS: CGFloat = 7
    static let controlM: CGFloat = 8
    static let controlL: CGFloat = 10
    static let card: CGFloat = 14
    static let panel: CGFloat = 18
    static let window: CGFloat = 26

    static func rect(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    static func controlRect(forHeight height: CGFloat) -> RoundedRectangle {
        let r = max(5, (height * 0.25).rounded())
        return RoundedRectangle(cornerRadius: r, style: .continuous)
    }
}

/// Crisp white vector silhouette of Cove's approved v4 emblem (floating pearl orb nestled
/// above the sweeping cove basin arc). Used in the onboarding animation.
struct CoveBrandMarkView: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                // Floating crystal pearl
                Circle()
                    .frame(width: s * 0.255, height: s * 0.255)
                    .offset(y: -s * 0.145)

                // Sweeping cove crescent basin
                CoveBasinArcShape()
                    .stroke(
                        style: StrokeStyle(
                            lineWidth: max(1.6, s * 0.145),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: s * 0.72, height: s * 0.42)
                    .offset(y: s * 0.135)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct CoveBasinArcShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let start = CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.18)
        let end = CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.minY + rect.height * 0.18)
        let ctrl1 = CGPoint(x: rect.minX + rect.width * 0.26, y: rect.maxY * 1.05)
        let ctrl2 = CGPoint(x: rect.maxX - rect.width * 0.26, y: rect.maxY * 1.05)
        p.move(to: start)
        p.addCurve(to: end, control1: ctrl1, control2: ctrl2)
        return p
    }
}

// MARK: - Navigation and preferences

public enum CovePreferencesTab: String, CaseIterable, Identifiable, Hashable {
    case appearance
    case behavior
    case appGroups
    case miniPlayer
    case messages
    case calendar
    case weather
    case permissions
    case about

    public var id: String { rawValue }

    static let groups: [[CovePreferencesTab]] = [
        [.appearance, .behavior, .appGroups],
        [.miniPlayer, .messages, .calendar, .weather],
        [.permissions, .about]
    ]

    var title: String {
        switch self {
        case .appearance:  return "Appearance"
        case .behavior:    return "Behavior"
        case .appGroups:   return "App Groups"
        case .miniPlayer:  return "Mini Player"
        case .messages:    return "Messages"
        case .calendar:    return "Calendar"
        case .weather:     return "Weather"
        case .permissions: return "Permissions"
        case .about:       return "About"
        }
    }

    var symbol: String {
        switch self {
        case .appearance:  return "paintpalette"
        case .behavior:    return "switch.2"
        case .appGroups:   return "square.grid.2x2.fill"
        case .miniPlayer:  return "music.note"
        case .messages:    return "message.fill"
        case .calendar:    return "calendar"
        case .weather:     return "cloud.sun.fill"
        case .permissions: return "lock.shield.fill"
        case .about:       return "info.circle.fill"
        }
    }
}

struct CovePreferencesSearchEntry: Identifiable, Hashable {
    let id: String
    let tab: CovePreferencesTab
    let title: String
    let section: String?
    let keywords: [String]
    let anchored: Bool

    init(page tab: CovePreferencesTab) {
        self.id = tab.rawValue
        self.tab = tab
        self.title = tab.title
        self.section = nil
        self.keywords = []
        self.anchored = false
    }

    init(tab: CovePreferencesTab, section: String, title: String, keywords: [String] = []) {
        self.id = "\(tab.rawValue):\(title)"
        self.tab = tab
        self.title = title
        self.section = section
        self.keywords = keywords
        self.anchored = true
    }
}

struct CovePreferencesSearchGroup: Identifiable {
    var id: CovePreferencesTab { tab }
    let tab: CovePreferencesTab
    let settings: [CovePreferencesSearchEntry]
}

private enum CoveSearchCatalog {
    static let entries: [CovePreferencesSearchEntry] = [
        .init(tab: .appearance, section: "Dock Style", title: "Dock Style", keywords: ["glass", "snow", "winter", "christmas", "tide", "ocean", "water", "bloom", "flower", "garden", "dusk", "city", "pixel", "retro", "cat", "night", "minecraft", "blocks", "voxel", "theme", "scene", "animated", "background"]),
        .init(tab: .appearance, section: "Position & Size", title: "Position on Screen", keywords: ["left", "bottom", "right", "edge", "orientation"]),
        .init(tab: .appearance, section: "Position & Size", title: "Display", keywords: ["monitor", "screen", "roaming", "multi-monitor", "primary", "pinned"]),
        .init(tab: .appearance, section: "Position & Size", title: "Icon Size", keywords: ["tile", "scale", "pixels", "pt"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnification", keywords: ["fisheye", "hover", "zoom", "wave"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnified Size", keywords: ["large", "zoom", "max"]),
        .init(tab: .appearance, section: "Position & Size", title: "Automatically hide and show the Dock", keywords: ["autohide", "auto hide", "hide", "show", "edge"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show indicators for open apps", keywords: ["dot", "running", "active"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show suggested and recent apps", keywords: ["recents", "history"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Dim hidden application icons", keywords: ["hidden", "opacity", "blur", "dim"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Festive Finder icon", keywords: ["christmas", "santa", "hat", "scarf", "finder", "holiday", "noel"]),
        .init(tab: .appearance, section: "Dock Profiles", title: "Active Profile", keywords: ["profile", "work", "focus", "presentation", "layout", "preset", "cove://"]),
        .init(tab: .appearance, section: "Dock Profiles", title: "Save Current Layout", keywords: ["profile", "preset"]),

        .init(tab: .appGroups, section: "Opening Style", title: "Default Group Style", keywords: ["group", "folder", "glass", "grid", "radial", "arc", "fan", "ios", "pages"]),
        .init(tab: .appGroups, section: "Dock Groups", title: "Dock Groups", keywords: ["group", "bundle", "folder", "apps", "add", "delete", "rename", "ungroup"]),

        .init(tab: .behavior, section: "App Launcher (ZApps)", title: "Use ZApps as the app launcher", keywords: ["zapps", "apps", "launchpad", "launcher", "zig", "spotlight", "option space", "finder"]),
        .init(tab: .behavior, section: "App Launcher (ZApps)", title: "Trackpad pinch", keywords: ["4–5 finger", "4 finger", "5 finger", "zapps", "trackpad", "pinch", "spread", "gesture", "multitouch"]),

        .init(tab: .behavior, section: "App Launcher (ZApps)", title: "Open ZApps", keywords: ["shortcut", "option space"]),
        .init(tab: .behavior, section: "System HUD", title: "Show system controls in the Dock", keywords: ["volume", "brightness", "backlight", "osd", "bezel", "hud", "notch", "speaker", "sun", "input", "telex", "caps lock", "bluetooth", "airpods", "battery", "magsafe", "microphone", "mic", "mute", "downloads", "finder", "drop shelf"]),
        .init(tab: .behavior, section: "System HUD", title: "Input source & Caps Lock", keywords: ["keyboard", "language", "vietnamese", "telex", "abc", "input", "caps lock"]),
        .init(tab: .behavior, section: "System HUD", title: "Bluetooth & battery events", keywords: ["bluetooth", "airpods", "headphones", "battery", "charging", "magsafe", "power"]),
        .init(tab: .behavior, section: "System HUD", title: "Show microphone controls", keywords: ["microphone", "mic", "mute", "unmute", "privacy", "call", "zoom", "meet"]),
        .init(tab: .behavior, section: "System HUD", title: "Downloads & Finder progress", keywords: ["downloads", "safari", "finder", "copy", "progress", "drop shelf", "activity"]),
        .init(tab: .behavior, section: "System HUD", title: "External display DDC/CI", keywords: ["ddc", "ci", "hdmi", "displayport", "usb-c", "external", "monitor", "brightness", "volume"]),
        .init(tab: .behavior, section: "System HUD", title: "Preview System HUD", keywords: ["volume", "brightness", "microphone", "input"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Privacy Shield", keywords: ["privacy", "shield", "screen share", "stream", "redact", "messages", "calendar", "zoom"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Hover window previews", keywords: ["expose", "thumbnails", "windows", "preview", "close", "hover"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Show Drop Shelf when dragging files", keywords: ["yoink", "dropover", "shelf", "drag", "drop", "files", "hold"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Open folder stacks on hover", keywords: ["downloads", "stack", "fan", "grid", "quicklook", "hover"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize Effect", keywords: ["genie", "scale", "suck", "metal", "animation"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize windows into app icon", keywords: ["fold", "collapse"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Hide the macOS Dock while Cove is running", keywords: ["suppress", "block", "hide", "stock", "apple", "dock.app", "background", "opt+cmd+d"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Automatically hide and show Cove", keywords: ["autohide", "edge"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-hide in fullscreen", keywords: ["fullscreen", "video", "game", "hide"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Launch Cove at login", keywords: ["launchd", "login", "startup", "boot", "launch agent"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-Hide Delay", keywords: ["delay", "seconds"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Animate opening applications", keywords: ["bounce", "launch", "jump"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Glass Ripple", keywords: ["reflection", "light", "hover", "badge", "indicator", "animations"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Enlarge icons when clicked", keywords: ["click", "press", "spring"]),

        .init(tab: .miniPlayer, section: "Inline Now Playing", title: "Show Mini Player in Dock", keywords: ["music", "spotify", "sodamusic", "media", "audio", "heart", "like"]),
        .init(tab: .miniPlayer, section: "Inline Now Playing", title: "Now Playing", keywords: ["track", "artist", "artwork", "paused"]),

        .init(tab: .messages, section: "Unread Contact Avatars", title: "Show unread Messages in the Dock", keywords: ["imessage", "sms", "avatars", "pill"]),
        .init(tab: .messages, section: "Unread Contact Avatars", title: "Maximum Avatars", keywords: ["count", "limit", "contacts"]),
        .init(tab: .messages, section: "Unread Contact Avatars", title: "Preview unread messages in the Dock", keywords: ["sample", "test", "preview"]),

        .init(tab: .calendar, section: "Calendar Integration", title: "Enable Calendar widget", keywords: ["calendar", "schedule", "events", "quick peek", "dock"]),
        .init(tab: .calendar, section: "Calendar Integration", title: "Display Style", keywords: ["popover", "hover", "inline", "dock", "pill", "capsule"]),
        .init(tab: .calendar, section: "Display Details", title: "Show event countdown", keywords: ["countdown", "next", "upcoming", "timer"]),
        .init(tab: .calendar, section: "Display Details", title: "Show lunar date", keywords: ["lunar", "am lich", "chinese", "vietnamese"]),
        .init(tab: .calendar, section: "Display Details", title: "Preview sample events on Dock", keywords: ["sample", "preview", "test", "calendar"]),

        .init(tab: .weather, section: "Weather Integration", title: "Enable Weather widget", keywords: ["weather", "forecast", "temperature", "rain", "uv", "dock"]),
        .init(tab: .weather, section: "Weather Integration", title: "Display Style", keywords: ["weather", "popover", "hover", "inline", "dock", "pill", "capsule"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Temperature Unit", keywords: ["celsius", "fahrenheit", "unit", "auto", "degrees"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Location", keywords: ["city", "automatic", "custom", "gps", "search"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Preview sample weather in the Dock", keywords: ["sample", "preview", "weather", "test"]),

        .init(tab: .permissions, section: "Permissions", title: "Accessibility", keywords: ["event tap", "genie", "tcc", "like"]),
        .init(tab: .permissions, section: "Permissions", title: "Screen Recording", keywords: ["capture", "window", "snapshot", "genie"]),
        .init(tab: .permissions, section: "Permissions", title: "Full Disk Access", keywords: ["messages", "chat.db", "sqlite", "full disk"]),
        .init(tab: .permissions, section: "Permissions", title: "Calendar", keywords: ["calendar", "eventkit", "events", "schedule"]),
        .init(tab: .permissions, section: "Permissions", title: "Location Services", keywords: ["weather", "location", "gps", "city", "corelocation"]),
        .init(tab: .permissions, section: "Permissions", title: "Contacts", keywords: ["photos", "avatars", "names"]),

        .init(tab: .about, section: "About", title: "Software Updates", keywords: ["sparkle", "downloads", "version"]),
        .init(tab: .about, section: "About", title: "Guided Setup", keywords: ["onboarding", "welcome", "tour"]),
        .init(tab: .about, section: "About", title: "macOS Dock Layout", keywords: ["import", "sync", "plist"]),
    ]

    static func groupedSearch(_ rawQuery: String) -> [CovePreferencesSearchGroup] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var groups: [CovePreferencesSearchGroup] = []
        for tab in CovePreferencesTab.allCases {
            let tabMatches = tab.title.lowercased().contains(q)
            let settingMatches = entries.filter { entry in
                entry.tab == tab && (
                    entry.title.lowercased().contains(q)
                    || (entry.section?.lowercased().contains(q) ?? false)
                    || entry.keywords.contains(where: { $0.contains(q) })
                )
            }
            if tabMatches || !settingMatches.isEmpty {
                groups.append(CovePreferencesSearchGroup(tab: tab, settings: settingMatches))
            }
        }
        return groups
    }
}

struct CoveRevealRequest: Equatable {
    let id = UUID()
    let title: String
    let scrolls: Bool
}

private struct CoveHighlightedSettingKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private extension EnvironmentValues {
    var coveHighlightedSetting: String? {
        get { self[CoveHighlightedSettingKey.self] }
        set { self[CoveHighlightedSettingKey.self] = newValue }
    }
}

struct CoveAppGroupMemberSnapshot: Identifiable, Hashable {
    let id: String
    let index: Int
    let label: String
    let path: String
    let bundleIdentifier: String
}

struct CoveAppGroupSnapshot: Identifiable {
    let id: String
    let name: String
    let styleRaw: Int
    let icon: NSImage?
    let members: [CoveAppGroupMemberSnapshot]

    var pageCount: Int {
        max(1, (members.count + Int(DK_APP_GROUP_PAGE_SIZE) - 1) / Int(DK_APP_GROUP_PAGE_SIZE))
    }
}

struct CoveInstalledAppOption: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let bundleIdentifier: String
}

struct CoveConnectedDisplayOption: Identifiable, Hashable {
    let id: String
    let name: String
    let isPrimary: Bool
}

@MainActor
final class CoveSettingsStore: ObservableObject {
    weak var controller: DKDockBarController?

    @Published var selectedTab: CovePreferencesTab = .appearance
    @Published var backStack: [CovePreferencesTab] = []
    @Published var forwardStack: [CovePreferencesTab] = []
    @Published var searchQuery: String = ""
    @Published private(set) var revealRequest: CoveRevealRequest?
    @Published private(set) var highlightedSetting: String?

    // Live preference bindings mirrored to DKPreferences
    @Published var orientation: Int = 0
    @Published var tileSize: Double = 54
    @Published var magnification: Bool = true
    @Published var largeSize: Double = 92
    @Published var showIndicators: Bool = true
    @Published var showRecents: Bool = true
    @Published var showHidden: Bool = false
    @Published var festiveFinderIcon: Bool = true
    @Published var appGroupStyle: Int = Int(DKAppGroupOpenStyleGlassGrid.rawValue)
    @Published var appGroups: [CoveAppGroupSnapshot] = []
    @Published var installedApps: [CoveInstalledAppOption] = []

    @Published var minimizeEffect: Int = 0
    @Published var minimizeToApp: Bool = false
    @Published var useZAppsLauncher: Bool = true
    @Published var zappsTrackpadPinchEnabled: Bool = true
    @Published var suppressStockDock: Bool = true
    @Published var autohide: Bool = false
    @Published var hideInFullscreen: Bool = true
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String? = nil
    @Published var autohideDelay: Double = 0.2
    @Published var launchAnimation: Bool = true
    @Published var dockFinish = CoveDockStyle.glass
    @Published var glassRipple = true
    @Published var pressScale: Bool = false
    @Published var showWindowPreviews: Bool = true
    @Published var showDropShelf: Bool = true
    @Published var stackHoverToOpen: Bool = true
    @Published var showBezelHUD: Bool = true
    @Published var bezelHUDInputAndCapsLock: Bool = true
    @Published var bezelHUDBluetoothAndBattery: Bool = true
    @Published var bezelHUDLiveMic: Bool = true
    @Published var bezelHUDDownloadsActivity: Bool = true
    @Published var externalDisplayDDCEnabled: Bool = true
    @Published var displayPlacementSelection: String = "roam"
    @Published var connectedDisplays: [CoveConnectedDisplayOption] = []
    @Published var privacyShieldMode: Int = Int(DKPrivacyShieldModeOff.rawValue)
    @Published var activeProfileName: String = "Default"
    @Published var availableProfiles: [String] = ["Default", "Work", "Focus", "Presentation"]
    @Published var newProfileDraftName: String = ""
    private var previewVolumeStep: Int = 78
    private var previewBrightnessStep: Int = 15
    private var previewInputVietnamese: Bool = false
    private var previewMicMuted: Bool = false

    @Published var showMiniPlayer: Bool = true

    @Published var showMessagesPill: Bool = true
    @Published var maxMessagesAvatars: Int = 2
    @Published var previewMessagesPill: Bool = false

    @Published var showCalendarWidget: Bool = true
    @Published var calendarDisplayStyle: Int = Int(DKCalendarDisplayStylePopover.rawValue)
    @Published var calendarShowCountdown: Bool = true
    @Published var calendarShowLunarDate: Bool = false
    @Published var previewCalendarEvents: Bool = false

    @Published var showWeatherWidget: Bool = false
    @Published var weatherDisplayStyle: Int = Int(DKWeatherDisplayStyleInlineDock.rawValue)
    @Published var weatherTempUnit: Int = Int(DKWeatherTempUnitAuto.rawValue)
    @Published var weatherUseCustomCity: Bool = false
    @Published var weatherCustomCity: String = ""
    @Published var weatherCustomLatitude: Double = 0.0
    @Published var weatherCustomLongitude: Double = 0.0
    @Published var weatherCityQuery: String = ""
    @Published var weatherCityResults: [DKWeatherCityResult] = []
    @Published var weatherIsSearchingCity: Bool = false
    @Published var weatherCityDidSearchEmpty: Bool = false
    @Published var weatherLiveSummary: String = "Updating live forecast…"
    @Published var previewWeather: Bool = false
    private var weatherSearchWorkItem: DispatchWorkItem?

    // Live TCC status
    @Published var accessibilityGranted: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var fullDiskAccessGranted: Bool = false
    @Published var calendarGranted: Bool = false
    @Published var calendarAccessDenied: Bool = false
    @Published var locationGranted: Bool = false
    @Published var locationAccessDenied: Bool = false
    @Published var contactsGranted: Bool = false
    @Published var contactsAccessDenied: Bool = false
    @Published var isCheckingPermissions: Bool = false

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    var hasActiveInlinePills: Bool {
        if showMiniPlayer && (controller?.miniPlayerRevealProgress ?? 0) > 0.1 { return true }
        if showMessagesPill && (controller?.messagesPillRevealProgress ?? 0) > 0.1 { return true }
        if showCalendarWidget && calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue) { return true }
        if showWeatherWidget && weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue) { return true }
        return false
    }

    var minimumInteractiveTileSize: Double {
        Double(DKDockBarController.minimumInteractiveTileSize(withInlinePills: hasActiveInlinePills))
    }

    init(controller: DKDockBarController?) {
        self.controller = controller
        syncFromController()
    }

    func select(_ tab: CovePreferencesTab, recordHistory: Bool = true) {
        guard tab != selectedTab else { return }
        if recordHistory {
            backStack.append(selectedTab)
            forwardStack.removeAll()
        }
        selectedTab = tab
    }

    func reveal(_ entry: CovePreferencesSearchEntry) {
        select(entry.tab)
        guard entry.anchored else {
            revealRequest = nil
            return
        }
        revealRequest = CoveRevealRequest(title: entry.title, scrolls: true)
    }

    func didReveal(_ request: CoveRevealRequest) {
        guard revealRequest == request else { return }
        revealRequest = nil
        guard request.scrolls else { return }
        highlightedSetting = request.title
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard self?.highlightedSetting == request.title else { return }
            self?.highlightedSetting = nil
        }
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(selectedTab)
        selectedTab = prev
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selectedTab)
        selectedTab = next
    }

    func syncFromController() {
        if let p = controller?.model.preferences {
            orientation = Int(p.orientation.rawValue)
            tileSize = Double(p.tileSize)
            magnification = p.magnification
            largeSize = Double(p.largeSize)
            showIndicators = p.showProcessIndicators
            showRecents = p.showRecents
            showHidden = p.showHidden
            festiveFinderIcon = p.festiveFinderIcon
            let st = Int(p.appGroupStyle.rawValue)
            appGroupStyle = (st == Int(DKAppGroupOpenStyleRadialArc.rawValue))
                ? Int(DKAppGroupOpenStyleRadialArc.rawValue)
                : Int(DKAppGroupOpenStyleGlassGrid.rawValue)
            minimizeEffect = Int(p.minimizeEffect.rawValue)
            minimizeToApp = p.minimizeToApplication
            useZAppsLauncher = p.useZAppsLauncher
            zappsTrackpadPinchEnabled = p.zappsTrackpadPinchEnabled
            suppressStockDock = p.suppressStockDock
            autohide = p.autohide
            hideInFullscreen = p.hideInFullscreen
            launchAtLogin = DKPreferences.isLaunchAtLoginEnabled()
            autohideDelay = Double(p.autohideDelay)
            launchAnimation = p.launchAnimation
            dockFinish = CoveDockStyle(rawValue: p.dockFinish.rawValue) ?? .glass
            glassRipple = p.glassRipple
            pressScale = p.enablePressScale
            showWindowPreviews = p.showWindowPreviews
            showDropShelf = p.showDropShelf
            stackHoverToOpen = p.stackHoverToOpen
            showBezelHUD = p.showBezelHUD
            bezelHUDInputAndCapsLock = p.bezelHUDInputAndCapsLock
            bezelHUDBluetoothAndBattery = p.bezelHUDBluetoothAndBattery
            bezelHUDLiveMic = p.bezelHUDLiveMic
            bezelHUDDownloadsActivity = p.bezelHUDDownloadsActivity
            externalDisplayDDCEnabled = p.externalDisplayDDCEnabled
            switch p.displayPlacementMode {
            case DKDisplayPlacementPrimary:
                displayPlacementSelection = "primary"
            case DKDisplayPlacementActiveDisplay:
                displayPlacementSelection = "active"
            case DKDisplayPlacementPinnedDisplay:
                if let uuid = p.pinnedDisplayUUID, !uuid.isEmpty {
                    displayPlacementSelection = "pin:\(uuid)"
                } else {
                    displayPlacementSelection = "primary"
                }
            default:
                displayPlacementSelection = "roam"
            }
            privacyShieldMode = Int(p.privacyShieldMode.rawValue)
            activeProfileName = p.activeProfileName.isEmpty ? "Default" : p.activeProfileName
            availableProfiles = p.availableProfileNames()
            showMiniPlayer = p.showMiniPlayer
            showMessagesPill = p.showMessagesPill
            maxMessagesAvatars = max(1, min(3, p.maxMessagesAvatars))
            showCalendarWidget = p.showCalendarWidget
            calendarDisplayStyle = Int(p.calendarDisplayStyle.rawValue)
            calendarShowCountdown = p.calendarShowCountdown
            calendarShowLunarDate = p.calendarShowLunarDate
            showWeatherWidget = p.showWeatherWidget
            weatherDisplayStyle = Int(p.weatherDisplayStyle.rawValue)
            weatherTempUnit = Int(p.weatherTempUnit.rawValue)
            weatherCustomCity = p.weatherCustomCity
            weatherCustomLatitude = p.weatherCustomLatitude
            weatherCustomLongitude = p.weatherCustomLongitude
            weatherUseCustomCity = !p.weatherCustomCity.isEmpty
            weatherCityQuery = p.weatherCustomCity
        }
        refreshLiveStatus()
        refreshConnectedDisplays()
        refreshAppGroups()
        if installedApps.isEmpty {
            loadInstalledAppsCatalog()
        }
    }

    func refreshConnectedDisplays() {
        let raw = DKDockBarController.connectedDisplaysInfo()
        connectedDisplays = raw.compactMap { dict in
            guard let uuid = dict["uuid"], !uuid.isEmpty else { return nil }
            let name = dict["name"] ?? "Display"
            let primary = (dict["primary"] == "1")
            return CoveConnectedDisplayOption(id: uuid, name: name, isPrimary: primary)
        }
    }

    func switchDockProfile(to name: String) {
        guard let ctrl = controller else { return }
        if ctrl.switch(toDockProfileNamed: name) {
            syncFromController()
        }
    }

    func saveCurrentAsProfile() {
        guard let ctrl = controller else { return }
        let target = newProfileDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = target.isEmpty ? activeProfileName : target
        if ctrl.model.preferences.saveCurrentState(asProfileNamed: finalName) {
            newProfileDraftName = ""
            syncFromController()
        }
    }

    func deleteActiveProfile() {
        guard let ctrl = controller, activeProfileName != "Default" else { return }
        if ctrl.model.preferences.deleteProfileNamed(activeProfileName) {
            ctrl.model.rebuildFromPreferences()
            if ctrl.model.observeSystem {
                ctrl.model.syncRunningApplications()
            }
            ctrl.model.refreshAllIcons()
            ctrl.actionsDidChangeDockPreferences(ctrl.actions)
            syncFromController()
        }
    }

    func refreshAppGroups() {
        guard let model = controller?.model else {
            appGroups = []
            return
        }
        appGroups = model.appGroupTiles().map { tile in
            let members: [CoveAppGroupMemberSnapshot] = tile.groupItems.enumerated().map { idx, rec in
                let recLabel = rec.label ?? ""
                let recPath = rec.path ?? ""
                let recBid = rec.bundleIdentifier ?? ""
                let name = recLabel.isEmpty
                    ? ((recPath as NSString).lastPathComponent as NSString).deletingPathExtension
                    : recLabel
                return CoveAppGroupMemberSnapshot(
                    id: "\(tile.identifier):\(idx):\(recPath):\(recBid)",
                    index: idx,
                    label: name.isEmpty ? "Application" : name,
                    path: recPath,
                    bundleIdentifier: recBid
                )
            }
            return CoveAppGroupSnapshot(
                id: tile.identifier,
                name: tile.label.isEmpty ? "App Group" : tile.label,
                styleRaw: Int(tile.groupStyle.rawValue),
                icon: tile.icon,
                members: members
            )
        }
    }

    func loadInstalledAppsCatalog() {
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
        let fm = FileManager.default
        var seen = Set<String>()
        var found: [CoveInstalledAppOption] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in items where name.hasSuffix(".app") {
                let fullPath = (dir as NSString).appendingPathComponent(name)
                if seen.contains(fullPath) { continue }
                seen.insert(fullPath)
                let bundle = Bundle(path: fullPath)
                let bid = bundle?.bundleIdentifier ?? ""
                if bid == "com.william.cove" || bid == "com.apple.finder" { continue }
                let display = (name as NSString).deletingPathExtension
                found.append(CoveInstalledAppOption(id: fullPath, name: display, path: fullPath, bundleIdentifier: bid))
            }
        }
        installedApps = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func createNewAppGroup(named rawName: String? = nil) {
        guard let model = controller?.model else { return }
        let idx = model.appGroupTiles().count + 1
        let name = (rawName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? rawName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (idx == 1 ? "Productivity" : "App Group \(idx)")
        let defaultApps: [DKTileRecord] = [
            "/System/Applications/Notes.app",
            "/System/Applications/Reminders.app",
        ].compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let rec = DKTileRecord()
            rec.kind = DKTileKindApplication
            rec.path = path
            rec.bundleIdentifier = Bundle(path: path)?.bundleIdentifier ?? ""
            rec.label = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return rec
        }
        _ = model.createAppGroupNamed(name, withApps: defaultApps, atPinnedIndex: UInt(NSNotFound), style: DKAppGroupOpenStyleDefault)
        refreshAppGroups()
        controller?.relayoutImmediate()
    }

    func renameAppGroup(id: String, to newName: String) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.renameGroupTile(tile, toName: newName) {
            // Update the matching snapshot in place so SwiftUI preserves group identity
            // and TextField focus while typing, and immediately refresh the Dock tooltip.
            if let idx = appGroups.firstIndex(where: { $0.id == id }) {
                let old = appGroups[idx]
                appGroups[idx] = CoveAppGroupSnapshot(
                    id: old.id,
                    name: tile.label.isEmpty ? newName : tile.label,
                    styleRaw: old.styleRaw,
                    icon: old.icon,
                    members: old.members
                )
            } else {
                refreshAppGroups()
            }
            controller?.relayoutImmediate()
        }
    }

    func setGroupStyle(_ rawStyle: Int, forGroupID id: String) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.setOpenStyle(DKAppGroupOpenStyle(rawValue: UInt32(rawStyle)), forGroupTile: tile) {
            refreshAppGroups()
        }
    }

    func addApp(path: String, bundleIdentifier: String, name: String, toGroupID id: String) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        let rec = DKTileRecord()
        rec.kind = DKTileKindApplication
        rec.path = path
        rec.bundleIdentifier = bundleIdentifier
        rec.label = name
        if model.addAppRecord(rec, toGroupTile: tile) {
            refreshAppGroups()
            controller?.relayoutImmediate()
        }
    }

    func pickAppFromDiskAndAdd(toGroupID id: String) {
        let panel = NSOpenPanel()
        panel.title = "Add Application to Group"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.path
                let bid = Bundle(url: url)?.bundleIdentifier ?? ""
                let name = url.deletingPathExtension().lastPathComponent
                addApp(path: path, bundleIdentifier: bid, name: name, toGroupID: id)
            }
        }
    }

    func moveApp(inGroupID id: String, fromIndex: Int, toIndex: Int) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.moveApp(inGroupTile: tile, from: UInt(fromIndex), to: UInt(toIndex)) {
            refreshAppGroups()
            controller?.relayoutImmediate()
        }
    }

    func removeApp(atIndex idx: Int, fromGroupID id: String, pinBackToDock: Bool) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.removeApp(at: UInt(idx), fromGroupTile: tile, pinBackToDock: pinBackToDock) {
            refreshAppGroups()
            controller?.relayoutImmediate()
        }
    }

    func ungroupApps(groupID id: String) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.ungroupTile(toDock: tile) {
            refreshAppGroups()
            controller?.relayoutImmediate()
        }
    }

    func deleteAppGroup(groupID id: String) {
        guard let model = controller?.model,
              let tile = model.tile(withIdentifier: id) else { return }
        if model.remove(tile) {
            refreshAppGroups()
            controller?.relayoutImmediate()
        }
    }

    func previewAppGroup(groupID id: String) {
        guard let ctrl = controller,
              let tile = ctrl.model.tile(withIdentifier: id) else { return }
        ctrl.actions(ctrl.actions, didRequestShowAppGroup: tile)
    }

    func refreshLiveStatus() {
        isCheckingPermissions = true
        accessibilityGranted = AXIsProcessTrusted()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        fullDiskAccessGranted = controller?.messagesMonitor.probeFullDiskAccess() ?? false
        calendarGranted = DKCalendarPeekController.hasCalendarAccess()
        calendarAccessDenied = DKCalendarPeekController.isCalendarAccessDenied()
        locationGranted = DKWeatherMonitor.hasLocationAccess()
        locationAccessDenied = DKWeatherMonitor.isLocationAccessDenied()
        contactsGranted = controller?.messagesMonitor.hasContactsAccess ?? false
        let cnStatus = CNContactStore.authorizationStatus(for: .contacts)
        contactsAccessDenied = (cnStatus == .denied || cnStatus == .restricted)

        if let wSnap = controller?.weatherMonitor.currentSnapshot {
            let unit = DKWeatherTempUnit(rawValue: UInt32(weatherTempUnit))
            let tempStr = DKWeatherMonitor.formattedTemperature(fromCelsius: wSnap.currentTempC, unit: unit)
            let srcSuffix = (wSnap.sourceName?.isEmpty == false) ? " · \(wSnap.sourceName!)" : ""
            weatherLiveSummary = "\(wSnap.cityName) · \(tempStr) \(wSnap.conditionName)\(srcSuffix)"
        } else if !weatherUseCustomCity && !locationGranted {
            weatherLiveSummary = "Allow location access or choose a city."
        } else {
            weatherLiveSummary = weatherUseCustomCity ? weatherCustomCity : "Using your current location."
        }

        isCheckingPermissions = false
    }

    func applyAndSave() {
        guard let ctrl = controller else { return }
        let p = ctrl.model.preferences
        p.orientation = DKOrientation(rawValue: UInt32(orientation))
        p.tileSize = Float(tileSize.rounded())
        p.magnification = magnification
        p.largeSize = Float(largeSize.rounded())
        p.showProcessIndicators = showIndicators
        p.showRecents = showRecents
        p.showHidden = showHidden
        p.festiveFinderIcon = festiveFinderIcon
        p.appGroupStyle = DKAppGroupOpenStyle(rawValue: UInt32(appGroupStyle))
        p.minimizeEffect = DKMinimizeEffect(rawValue: UInt32(minimizeEffect))
        p.minimizeToApplication = minimizeToApp
        p.useZAppsLauncher = useZAppsLauncher
        p.zappsTrackpadPinchEnabled = zappsTrackpadPinchEnabled
        p.suppressStockDock = suppressStockDock
        p.autohide = autohide
        p.hideInFullscreen = hideInFullscreen
        p.autohideDelay = Float(autohideDelay)
        p.launchAnimation = launchAnimation
        p.dockFinish = DKDockFinish(rawValue: dockFinish.rawValue)
        p.glassRipple = glassRipple
        p.enablePressScale = pressScale
        p.showWindowPreviews = showWindowPreviews
        p.showDropShelf = showDropShelf
        p.stackHoverToOpen = stackHoverToOpen
        p.showBezelHUD = showBezelHUD
        p.bezelHUDInputAndCapsLock = bezelHUDInputAndCapsLock
        p.bezelHUDBluetoothAndBattery = bezelHUDBluetoothAndBattery
        p.bezelHUDLiveMic = bezelHUDLiveMic
        p.bezelHUDDownloadsActivity = bezelHUDDownloadsActivity
        p.externalDisplayDDCEnabled = externalDisplayDDCEnabled
        if displayPlacementSelection == "primary" {
            p.displayPlacementMode = DKDisplayPlacementPrimary
            p.pinnedDisplayUUID = nil
        } else if displayPlacementSelection == "active" {
            p.displayPlacementMode = DKDisplayPlacementActiveDisplay
            p.pinnedDisplayUUID = nil
        } else if displayPlacementSelection.hasPrefix("pin:") {
            let uuid = String(displayPlacementSelection.dropFirst(4))
            p.displayPlacementMode = DKDisplayPlacementPinnedDisplay
            p.pinnedDisplayUUID = uuid.isEmpty ? nil : uuid
        } else {
            p.displayPlacementMode = DKDisplayPlacementRoamBottomEdge
            p.pinnedDisplayUUID = nil
        }
        p.privacyShieldMode = DKPrivacyShieldMode(rawValue: UInt32(privacyShieldMode))
        p.showMiniPlayer = showMiniPlayer
        p.showMessagesPill = showMessagesPill
        p.maxMessagesAvatars = max(1, min(3, maxMessagesAvatars))
        p.showCalendarWidget = showCalendarWidget
        p.calendarDisplayStyle = DKCalendarDisplayStyle(rawValue: UInt32(calendarDisplayStyle))
        p.calendarShowCountdown = calendarShowCountdown
        p.calendarShowLunarDate = calendarShowLunarDate
        p.showWeatherWidget = showWeatherWidget
        p.weatherDisplayStyle = DKWeatherDisplayStyle(rawValue: UInt32(weatherDisplayStyle))
        p.weatherTempUnit = DKWeatherTempUnit(rawValue: UInt32(weatherTempUnit))
        if weatherUseCustomCity && !weatherCustomCity.isEmpty {
            p.weatherCustomCity = weatherCustomCity
            p.weatherCustomLatitude = weatherCustomLatitude
            p.weatherCustomLongitude = weatherCustomLongitude
        } else {
            p.weatherCustomCity = ""
            p.weatherCustomLatitude = 0.0
            p.weatherCustomLongitude = 0.0
        }
        p.save()
        ctrl.model.syncRunningApplications()
        ctrl.actionsDidChangeDockPreferences(ctrl.actions)
        ctrl.relayoutImmediate()
    }

    func triggerBezelHUDVolumePreview() {
        guard let ctrl = controller else { return }
        if !showBezelHUD {
            showBezelHUD = true
            applyAndSave()
        }
        let next = (previewVolumeStep >= 88) ? 72 : (previewVolumeStep + 7)
        let dir = (next >= previewVolumeStep) ? 1 : -1
        previewVolumeStep = next
        ctrl.previewBezelHUDKind(.volume, value: Float(next) / 100.0, muted: false, direction: dir)
    }

    func triggerBezelHUDBrightnessPreview() {
        guard let ctrl = controller else { return }
        if !showBezelHUD {
            showBezelHUD = true
            applyAndSave()
        }
        let next: Int
        if previewBrightnessStep < 50 {
            next = 55
        } else if previewBrightnessStep < 90 {
            next = 95
        } else {
            next = 15
        }
        let dir = (next >= previewBrightnessStep) ? 1 : -1
        previewBrightnessStep = next
        ctrl.previewBezelHUDKind(.brightness, value: Float(next) / 100.0, muted: false, direction: dir)
    }

    func triggerBezelHUDInputPreview() {
        guard let ctrl = controller else { return }
        if !showBezelHUD {
            showBezelHUD = true
            applyAndSave()
        }
        previewInputVietnamese.toggle()
        let ev = DKSystemHUDEvent()
        ev.kind = .inputSource
        ev.titleText = previewInputVietnamese ? "Vietnamese Telex" : "ABC"
        ev.subtitleBadge = previewInputVietnamese ? "VI" : "EN"
        ev.hasNumericValue = false
        ev.displayDuration = 2.0
        ctrl.systemHUDMonitor.injectTestSystemEvent(ev)
    }

    func triggerBezelHUDMicPreview() {
        guard let ctrl = controller else { return }
        if !showBezelHUD {
            showBezelHUD = true
            applyAndSave()
        }
        previewMicMuted.toggle()
        let ev = DKSystemHUDEvent()
        ev.kind = .micActivity
        ev.muted = previewMicMuted
        ev.activeFlag = true
        ev.titleText = previewMicMuted ? "Mic Muted" : "Mic Active"
        ev.subtitleBadge = previewMicMuted ? "Unmute" : "Mute"
        ev.hasNumericValue = false
        ev.persistent = false
        ev.displayDuration = 2.6
        ctrl.systemHUDMonitor.injectTestSystemEvent(ev)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try DKPreferences.setLaunchAtLoginEnabled(enabled)
            launchAtLogin = DKPreferences.isLaunchAtLoginEnabled()
            launchAtLoginError = nil
        } catch {
            launchAtLogin = DKPreferences.isLaunchAtLoginEnabled()
            launchAtLoginError = error.localizedDescription
        }
    }

    func toggleMessagesPreview(_ enabled: Bool) {
        previewMessagesPill = enabled
        guard let ctrl = controller else { return }
        if enabled {
            if !showMessagesPill {
                showMessagesPill = true
                applyAndSave()
            }
            ctrl.messagesMonitor.injectTest(DKMessagesMonitor.samplePreviewThreads())
        } else {
            ctrl.messagesMonitor.injectTest(nil)
        }
    }

    func toggleCalendarPreview(_ enabled: Bool) {
        previewCalendarEvents = enabled
        guard let ctrl = controller else { return }
        if enabled {
            if !showCalendarWidget {
                showCalendarWidget = true
                applyAndSave()
            }
            let sample = DKCalendarPeekController.samplePreviewEvents(for: Date())
            ctrl.calendarPeekController.injectTestTodayEvents(sample)
            ctrl.actionsDidChangeDockPreferences(ctrl.actions)
            if calendarDisplayStyle == Int(DKCalendarDisplayStylePopover.rawValue),
               let calTile = ctrl.model.tile(forBundleIdentifier: "com.apple.iCal") {
                ctrl.presentCalendarPeek(for: calTile)
            }
        } else {
            ctrl.calendarPeekController.injectTestTodayEvents(nil)
            ctrl.calendarPeekController.dismiss(animated: true)
            ctrl.actionsDidChangeDockPreferences(ctrl.actions)
        }
    }

    func toggleWeatherPreview(_ enabled: Bool) {
        previewWeather = enabled
        guard let ctrl = controller else { return }
        if enabled {
            guard showWeatherWidget else {
                previewWeather = false
                return
            }
            ctrl.weatherMonitor.injectTest(DKWeatherMonitor.samplePreviewSnapshot())
            ctrl.actionsDidChangeDockPreferences(ctrl.actions)
            if weatherDisplayStyle == Int(DKWeatherDisplayStylePopover.rawValue) {
                ctrl.presentWeatherPeek(for: ctrl.model.tile(forBundleIdentifier: "com.apple.weather"))
            }
        } else {
            ctrl.weatherMonitor.injectTest(nil)
            ctrl.weatherPeekController.dismiss(animated: true)
            ctrl.actionsDidChangeDockPreferences(ctrl.actions)
        }
        refreshLiveStatus()
    }

    func searchWeatherCity(_ query: String, immediate: Bool = false) {
        weatherSearchWorkItem?.cancel()
        weatherSearchWorkItem = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            weatherCityResults = []
            weatherIsSearchingCity = false
            weatherCityDidSearchEmpty = false
            return
        }
        weatherIsSearchingCity = true
        weatherCityDidSearchEmpty = false
        let work = DispatchWorkItem { [weak self] in
            guard self?.showWeatherWidget == true else { return }
            DKWeatherMonitor.searchCities(matchingQuery: trimmed) { [weak self] results in
                Task { @MainActor in
                    guard let self, self.showWeatherWidget else { return }
                    if self.weatherCityQuery.trimmingCharacters(in: .whitespacesAndNewlines) != trimmed {
                        return
                    }
                    self.weatherIsSearchingCity = false
                    self.weatherCityResults = results
                    self.weatherCityDidSearchEmpty = results.isEmpty
                }
            }
        }
        weatherSearchWorkItem = work
        if immediate {
            DispatchQueue.main.async(execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        }
    }

    func selectWeatherCity(_ city: DKWeatherCityResult) {
        weatherSearchWorkItem?.cancel()
        weatherUseCustomCity = true
        weatherCustomCity = city.name
        weatherCustomLatitude = city.latitude
        weatherCustomLongitude = city.longitude
        weatherCityQuery = city.displayLabel
        weatherCityResults = []
        weatherIsSearchingCity = false
        weatherCityDidSearchEmpty = false
        applyAndSave()
        refreshLiveStatus()
    }

    func selectPresetCity(name: String, label: String, latitude: Double, longitude: Double) {
        weatherSearchWorkItem?.cancel()
        weatherUseCustomCity = true
        weatherCustomCity = name
        weatherCustomLatitude = latitude
        weatherCustomLongitude = longitude
        weatherCityQuery = label
        weatherCityResults = []
        weatherIsSearchingCity = false
        weatherCityDidSearchEmpty = false
        applyAndSave()
        refreshLiveStatus()
    }

    func requestLocation() {
        if locationGranted {
            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
            return
        }
        DKWeatherMonitor.requestLocationAccess { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                self.refreshLiveStatus()
                if granted {
                    self.controller?.weatherMonitor.refreshNow()
                }
            }
        }
    }

    func openAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openScreenRecording() {
        CGRequestScreenCaptureAccess()
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openFullDiskAccess() {
        // Trigger a live TCC read probe first so macOS registers Cove in Full Disk Access
        _ = controller?.messagesMonitor.probeFullDiskAccess()
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        refreshLiveStatus()
    }

    func requestCalendar() {
        if calendarGranted {
            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
            return
        }
        DKCalendarPeekController.requestCalendarAccess { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                self.refreshLiveStatus()
                if granted {
                    self.controller?.calendarPeekController.refreshTodayEventsNow()
                    if let ctrl = self.controller {
                        ctrl.actionsDidChangeDockPreferences(ctrl.actions)
                    }
                }
            }
        }
    }

    func requestContacts() {
        let st = CNContactStore.authorizationStatus(for: .contacts)
        if contactsGranted || st == .denied || st == .restricted {
            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
            return
        }
        CNContactStore().requestAccess(for: .contacts) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.controller?.messagesMonitor.refreshNow()
                self?.refreshLiveStatus()
            }
        }
    }

    func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Settings controls

private extension View {
    func settingsForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 8, for: .scrollContent)
    }

    func settingAnchor(_ title: String) -> some View {
        modifier(CoveSettingAnchor(title: title))
    }
}

private struct CoveSettingAnchor: ViewModifier {
    let title: String
    @Environment(\.coveHighlightedSetting) private var highlightedSetting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(highlightedSetting == title ? 0.14 : 0))
                    .padding(-4)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: highlightedSetting == title)
            }
            .id(title)
    }
}

private struct CoveSettingRow<Content: View>: View {
    let title: String
    var description: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        LabeledContent {
            content()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let description {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .settingAnchor(title)
    }
}

// Keep the discrete values for keyboard, VoiceOver and drag without a row of tick marks.
private struct CoveValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    let save: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: Double { min(range.upperBound, max(range.lowerBound, value)) }
    private var label: String {
        step < 1 ? String(format: "%.2f s", current) : "\(Int(current.rounded())) pt"
    }

    private func update(_ proposed: Double) {
        let increment = ((proposed - range.lowerBound) / step).rounded()
        let next = min(range.upperBound, max(range.lowerBound, range.lowerBound + increment * step))
        guard next != value else { return }
        value = next
        save()
    }

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { current }, set: update), in: range)
                .frame(width: 170)
                .accessibilityLabel(title)
                .accessibilityValue(label)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: update(current + step)
                    case .decrement: update(current - step)
                    @unknown default: break
                    }
                }
                .onMoveCommand { direction in
                    switch direction {
                    case .left, .down: update(current - step)
                    case .right, .up: update(current + step)
                    @unknown default: break
                    }
                }
            Text(label)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
                .contentTransition(.numericText(value: current))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: current)
                .accessibilityHidden(true)
        }
    }
}

private struct CoveToggle: View {
    let title: String
    let description: String?
    @Binding var isOn: Bool

    init(_ title: String, description: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.description = description
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            if let description { Text(description) }
        }
        .accessibilityLabel(title)
        .settingAnchor(title)
    }
}

// The preview drawings have their own coordinate systems. Only the aspect ratio
// participates in form sizing, so neither a drawing nor its selection ring widens a row.
private struct CoveChoiceStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(reduceMotion ? nil : CoveSettingsMotion.move, value: configuration.isPressed)
    }
}

private struct CoveVisualOptionTile<Thumbnail: View>: View {
    let title: String
    let isSelected: Bool
    let size: CGSize
    let action: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Color.clear
                    .aspectRatio(size.width / size.height, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            thumbnail()
                                .frame(width: size.width, height: size.height)
                                .scaleEffect(!reduceMotion && hovered ? 1.035 : 1)
                                .scaleEffect(proxy.size.width / size.width, anchor: .topLeading)
                        }
                    }
                    .clipShape(CoveRadius.rect(7))
                    .overlay { CoveRadius.rect(7).strokeBorder(.separator) }
                    .padding(3)
                    .overlay {
                        CoveRadius.rect(10)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .accessibilityHidden(true)

                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected || hovered ? .primary : .secondary)
            }
            .frame(maxWidth: size.width + 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(CoveChoiceStyle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : CoveSettingsMotion.move, value: hovered)
        .animation(reduceMotion ? nil : CoveSettingsMotion.select, value: isSelected)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum CoveMockupEra {
    /// Adapts every mockup automatically to macOS 14/15 (classic frosted FloorLayer & r=4 cartouche)
    /// vs macOS 26/27 (Tahoe Liquid Glass & capsule tooltips) using Cove's capability-driven era profile.
    static var isLiquidGlass: Bool {
        DKIconAppearanceMonitor.currentVisualEra() != .classic
    }
}

private final class CoveMiniDesktopWallpaperCache {
    static let shared = CoveMiniDesktopWallpaperCache()
    private var cachedImage: NSImage?
    private var didAttemptLoad = false

    func thumbnailImage() -> NSImage? {
        if didAttemptLoad { return cachedImage }
        didAttemptLoad = true

        var candidateURLs: [URL] = []
        if let screen = NSScreen.main ?? NSScreen.screens.first,
           let url = NSWorkspace.shared.desktopImageURL(for: screen) {
            candidateURLs.append(url)
        }
        if CoveMockupEra.isLiquidGlass {
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Wallpapers/.default/DefaultAerial.jpg"))
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sequoia.heic"))
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"))
        } else {
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sequoia.heic"))
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"))
            candidateURLs.append(URL(fileURLWithPath: "/System/Library/Wallpapers/.default/DefaultAerial.jpg"))
        }

        for url in candidateURLs {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            let ext = url.pathExtension.lowercased()
            if ext == "mov" || ext == "mp4" || ext == "m4v" { continue }
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 560,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                cachedImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                return cachedImage
            }
        }
        return nil
    }
}

private enum CoveMockupRealApp: String, Hashable {
    case finder
    case safari
    case messages
    case calendar
    case weather
    case notes
    case mail
    case music
    case photos
    case settings
    case appStore
    case maps
    case trash
    case appGroup2x2
}

private final class CoveMiniRealIconCache {
    static let shared = CoveMiniRealIconCache()
    private var cache: [String: NSImage] = [:]
    private var cachedGeneration: UInt32 = .max

    func image(for app: CoveMockupRealApp) -> NSImage? {
        let mon = DKIconAppearanceMonitor.shared
        let gen = mon.changeCount
        if cachedGeneration != gen {
            cache.removeAll()
            cachedGeneration = gen
        }
        let key = app.rawValue
        if let hit = cache[key] { return hit }

        let resolved = loadImage(for: app, monitor: mon)
        if let resolved { cache[key] = resolved }
        return resolved
    }

    private func loadImage(for app: CoveMockupRealApp, monitor: DKIconAppearanceMonitor) -> NSImage? {
        let modern = CoveMockupEra.isLiquidGlass
        switch app {
        case .calendar:
            return DKTrashMonitor.calendarIcon(for: Date(), size: 64, modernStyle: modern)
        case .trash:
            return DKTrashMonitor.trashIcon(
                forFull: false,
                style: monitor.style,
                tintColor: monitor.tintColor,
                darkAppearance: true
            )
        case .appGroup2x2:
            return nil
        default:
            let paths = candidatePaths(for: app)
            let fm = FileManager.default
            for path in paths where fm.fileExists(atPath: path) {
                if let cg = monitor.copyCGImage(forFilePath: path, size: 64, forGlassBackdrop: false) {
                    return NSImage(cgImage: cg, size: NSSize(width: 64, height: 64))
                }
                let raw = NSWorkspace.shared.icon(forFile: path)
                raw.size = NSSize(width: 64, height: 64)
                return raw
            }
            return nil
        }
    }

    private func candidatePaths(for app: CoveMockupRealApp) -> [String] {
        switch app {
        case .finder:   return ["/System/Library/CoreServices/Finder.app"]
        case .safari:   return ["/System/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app", "/System/Applications/Safari.app"]
        case .messages: return ["/System/Applications/Messages.app"]
        case .weather:  return ["/System/Applications/Weather.app"]
        case .notes:    return ["/System/Applications/Notes.app"]
        case .mail:     return ["/System/Applications/Mail.app"]
        case .music:    return ["/System/Applications/Music.app"]
        case .photos:   return ["/System/Applications/Photos.app"]
        case .settings: return ["/System/Applications/System Settings.app"]
        case .appStore: return ["/System/Applications/App Store.app"]
        case .maps:     return ["/System/Applications/Maps.app"]
        case .calendar, .trash, .appGroup2x2: return []
        }
    }
}

private struct CoveMiniRealIconView: View {
    let app: CoveMockupRealApp
    let size: CGFloat
    var isRunning: Bool = false

    var body: some View {
        VStack(spacing: 1.5) {
            iconContent
                .frame(width: size, height: size)

            if isRunning {
                Circle()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: max(1.6, size * 0.14), height: max(1.6, size * 0.14))
                    .shadow(color: .black.opacity(0.4), radius: 0.6)
            }
        }
    }

    @ViewBuilder
    private var iconContent: some View {
        if app == .appGroup2x2 {
            let r = max(2.2, size * 0.24)
            let cell = max(3.2, size * 0.34)
            let gap = max(1.0, size * 0.08)
            ZStack {
                CoveMiniEraSurface(cornerRadius: r, isDockFloor: false, darkStrength: 0.48)
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        miniSubIcon(.mail, size: cell)
                        miniSubIcon(.notes, size: cell)
                    }
                    HStack(spacing: gap) {
                        miniSubIcon(.photos, size: cell)
                        miniSubIcon(.music, size: cell)
                    }
                }
            }
            .frame(width: size * 0.88, height: size * 0.88)
            .shadow(color: .black.opacity(0.30), radius: 1.5, y: 0.8)
        } else if let img = CoveMiniRealIconCache.shared.image(for: app) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.8)
        } else {
            fallbackIcon
        }
    }

    @ViewBuilder
    private func miniSubIcon(_ sub: CoveMockupRealApp, size: CGFloat) -> some View {
        if let img = CoveMiniRealIconCache.shared.image(for: sub) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: max(1.0, size * 0.24), style: .continuous)
                .fill(Color.white.opacity(0.72))
                .frame(width: size, height: size)
        }
    }

    private var fallbackIcon: some View {
        let r = max(2.0, size * 0.23)
        let color: Color = {
            switch app {
            case .finder, .safari, .mail, .appStore, .weather: return Color(red: 0.18, green: 0.54, blue: 0.96)
            case .messages, .maps: return Color(red: 0.24, green: 0.82, blue: 0.42)
            case .music: return Color(red: 0.96, green: 0.26, blue: 0.38)
            case .notes: return Color(red: 0.98, green: 0.78, blue: 0.16)
            case .calendar, .photos: return Color(white: 0.96)
            default: return Color(white: 0.62)
            }
        }()
        return RoundedRectangle(cornerRadius: r, style: .continuous)
            .fill(color)
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.white.opacity(0.24), lineWidth: 0.4))
            .frame(width: size * 0.86, height: size * 0.86)
    }
}

private struct CoveMiniEraSurface: View {
    let cornerRadius: CGFloat
    var isDockFloor: Bool = false
    var darkStrength: Double = 0.50

    var body: some View {
        let isGlass = CoveMockupEra.isLiquidGlass
        let resolvedRadius = isGlass ? cornerRadius : min(cornerRadius, isDockFloor ? 7.0 : 8.5)
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        ZStack {
            if isGlass {
                // macOS 26/27 Tahoe Liquid Glass surface (deep translucent glass + luminous specular rim)
                shape.fill(Color(red: 0.04, green: 0.10, blue: 0.18).opacity(darkStrength))
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.03), Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.58), Color.white.opacity(0.16), Color.white.opacity(0.36)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.7
                )
            } else {
                // macOS 14/15 Sonoma & Sequoia classic 6-layer FloorLayer / frosted backdrop
                shape.fill(Color(white: 0.11).opacity(min(0.82, darkStrength + 0.20)))
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 0.55)
                    .padding(0.45)
                shape.strokeBorder(Color.black.opacity(0.42), lineWidth: 0.5)
            }
        }
    }
}

private struct CoveMiniEraTooltip: View {
    let text: String

    var body: some View {
        let isGlass = CoveMockupEra.isLiquidGlass
        let r: CGFloat = isGlass ? 6.5 : 3.0
        Text(text)
            .font(.system(size: 6.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2.0)
            .background(CoveMiniEraSurface(cornerRadius: r, isDockFloor: false, darkStrength: 0.64))
            .shadow(color: .black.opacity(0.40), radius: 2.5, y: 1)
    }
}

/// Sleek Snapzy-style miniature Mac display screen bezel wrapping real macOS wallpaper,
/// era-accurate top menu bar (Tahoe transparent vs Sonoma/Sequoia frosted), and 1:1 Cove UI.
private struct CoveMiniMacScreenFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let isGlass = CoveMockupEra.isLiquidGlass
        ZStack {
            // Subtle dark obsidian Mac display bezel
            Color(red: 0.07, green: 0.08, blue: 0.10)

            GeometryReader { geo in
                ZStack(alignment: .top) {
                    // 1. Real desktop wallpaper (current display / DefaultAerial / Sequoia / Sonoma)
                    if let img = CoveMiniDesktopWallpaperCache.shared.thumbnailImage() {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        LinearGradient(
                            colors: isGlass
                                ? [Color(red: 0.05, green: 0.14, blue: 0.24), Color(red: 0.04, green: 0.22, blue: 0.30), Color(red: 0.03, green: 0.11, blue: 0.19)]
                                : [Color(red: 0.09, green: 0.16, blue: 0.28), Color(red: 0.15, green: 0.24, blue: 0.34), Color(red: 0.07, green: 0.12, blue: 0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }

                    // Subtle contrast vignette so miniature glass surfaces read razor-sharp on any wallpaper
                    LinearGradient(
                        colors: [Color.black.opacity(0.10), Color.clear, Color.black.opacity(0.20)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    // 2. Era-accurate macOS menu bar + centered subtle MacBook notch dot
                    ZStack(alignment: .top) {
                        HStack(spacing: 4.5) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 5.0, weight: .semibold))
                            Text("Finder")
                                .font(.system(size: 5.0, weight: .semibold))
                            Text("File")
                                .font(.system(size: 4.7, weight: .regular))
                                .opacity(0.78)
                            Text("Edit")
                                .font(.system(size: 4.7, weight: .regular))
                                .opacity(0.78)
                            Spacer(minLength: 0)
                            Image(systemName: "wifi")
                                .font(.system(size: 4.5, weight: .medium))
                            Text("9:41")
                                .font(.system(size: 4.7, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(Color.white.opacity(0.92))
                        .shadow(color: .black.opacity(isGlass ? 0.55 : 0.20), radius: 1, y: 0.4)
                        .padding(.horizontal, 7)
                        .frame(height: 9.5)
                        .background(isGlass ? Color.black.opacity(0.10) : Color.black.opacity(0.34))

                        // Subtle MacBook camera notch centered on top bezel
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 2.8,
                            bottomTrailingRadius: 2.8,
                            topTrailingRadius: 0
                        )
                        .fill(Color(red: 0.07, green: 0.08, blue: 0.10))
                        .frame(width: 16, height: 3.6)
                    }

                    // 3. 1:1 Cove Dock & Feature Scene
                    content()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            )
            .padding(2.8)
            .overlay(
                RoundedRectangle(cornerRadius: 10.0, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
            )
        }
    }
}

enum CoveDockStyle: UInt32, CaseIterable {
    case glass = 0, snow = 1, bloom = 2, dusk = 3, tide = 4, minecraft = 5

    static let gallery: [CoveDockStyle] = [.glass, .bloom, .tide, .snow, .dusk, .minecraft]
    static let columns = Array(repeating: GridItem(.flexible(minimum: 1), spacing: 5), count: gallery.count)

    var title: String {
        switch self {
        case .glass: return "Glass"
        case .snow: return "Snow"
        case .tide: return "Tide"
        case .bloom: return "Bloom"
        case .dusk: return "Night City"
        case .minecraft: return "Minecraft"
        }
    }

    var detail: String {
        switch self {
        case .glass: return "Glass follows your Mac’s appearance."
        case .snow: return "Brush snow off the pines under the northern lights."
        case .tide: return "A sailboat rides the waves as fish leap through your wake."
        case .bloom: return "Flowers open and a butterfly follows your pointer."
        case .dusk: return "Light up the skyline as the last train passes."
        case .minecraft: return "Unearth glowing blocks in a tiny pixel forest."
        }
    }
}

private enum CoveSettingsMotion {
    static let select = Animation.spring(duration: 0.32, bounce: 0.14)
    static let move = Animation.spring(duration: 0.19, bounce: 0.06)
    static let swap = Animation.easeInOut(duration: 0.18)
}

// The illustrated backdrops belong to Settings. The layer painted above them
// is the same native scene that drives the real Dock.
private extension CoveDockStyle {
    var artworkName: String { self == .dusk ? "Dusk" : title }

    @MainActor
    func illustration(_ prefix: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: prefix + artworkName, withExtension: "jpg",
                                        subdirectory: "DockScenes") else { return nil }
        return NSImage(contentsOf: url)
    }
}

private struct CoveScenery: View {
    let style: CoveDockStyle
    var miniature = false

    @MainActor private static let vistas = images("Vista")
    @MainActor private static let chips = images("Chip")

    @MainActor private static func images(_ prefix: String) -> [CoveDockStyle: NSImage] {
        Dictionary(uniqueKeysWithValues: CoveDockStyle.allCases.compactMap { style in
            style.illustration(prefix).map { (style, $0) }
        })
    }

    var body: some View {
        if let image = (miniature ? Self.chips : Self.vistas)[style] {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            Color(nsColor: .underPageBackgroundColor)
        }
    }
}

private final class CoveStyleSceneView: NSView {
    private let scene: DKDockThemeScene
    private let style: CoveDockStyle
    var floorHeight: CGFloat = 44
    var reducedMotion = false
    var contact: CGFloat?

    init(style: CoveDockStyle) {
        self.style = style
        scene = DKDockThemeScene(finish: DKDockFinish(rawValue: style.rawValue))
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(scene)
        scene.decorated = true
        scene.bodyLayer.masksToBounds = true
        scene.bodyLayer.cornerRadius = style == .minecraft ? 6 : (style == .bloom ? 16 : 28)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let scale = floorHeight / 66
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scene.setAffineTransform(.identity)
        scene.layout(inBounds: CGRect(x: 0, y: 0, width: bounds.width / scale, height: 66),
                     bodyHeight: 66, orientation: DKOrientation(rawValue: 0), scale: window?.backingScaleFactor ?? 2)
        scene.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        scene.position = CGPoint(x: bounds.midX, y: floorHeight / 2)
        CATransaction.commit()
        updateContact()
    }

    func updateContact() {
        guard scene.bounds.width > 0 else { return }
        scene.pointerMoved(to: CGPoint(x: (contact ?? 0) * scene.bounds.width, y: 33), active: contact != nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scene.paused = window == nil
    }
}

private struct CovePreviewFloor: NSViewRepresentable {
    let style: CoveDockStyle
    let height: CGFloat
    let contact: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> CoveStyleSceneView { CoveStyleSceneView(style: style) }

    func updateNSView(_ view: CoveStyleSceneView, context: Context) {
        let newContact = reduceMotion ? nil : contact
        if view.floorHeight != height || view.reducedMotion != reduceMotion {
            view.reducedMotion = reduceMotion
            view.floorHeight = height
            view.needsLayout = true
        }
        if view.contact != newContact {
            view.contact = newContact
            view.updateContact()
        }
    }
}

private struct CoveDockStage: View {
    let style: CoveDockStyle
    let tileSize: Double
    let largeSize: Double
    let magnification: Bool
    let indicators: Bool
    @State private var pointer: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let apps: [CoveMockupRealApp] = [.finder, .safari, .messages, .mail, .maps, .photos, .music, .notes, .settings]

    var body: some View {
        GeometryReader { proxy in
            let size: CGFloat = min(proxy.size.width / 11, 44, max(24, CGFloat(tileSize) * 0.62))
            let width = size * 10.2
            let height = size * 1.29
            let contact: CGFloat? = pointer.map { min(1, max(0, ($0 - proxy.size.width / 2) / width + 0.5)) }

            ZStack(alignment: .bottom) {
                CoveScenery(style: style)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .id(style)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: style)

                ZStack(alignment: .bottom) {
                    if style == .glass {
                        if #available(macOS 26, *) {
                            Color.clear.frame(height: height)
                                .glassEffect(.regular, in: Capsule())
                        } else {
                            CoveMiniEraSurface(cornerRadius: height * 0.42, isDockFloor: true)
                                .frame(height: height)
                        }
                    } else {
                        CovePreviewFloor(style: style, height: height, contact: contact)
                            .frame(height: proxy.size.height - 12)
                            .id(style)
                            .transition(.opacity)
                    }
                }
                .frame(width: width)
                .shadow(color: .black.opacity(0.20), radius: 6, y: 4)
                .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: style)
                .padding(.bottom, 12)

                HStack(spacing: size * 0.08) {
                    ForEach(apps.indices, id: \.self) { index in
                        appIcon(index, size: size, contact: contact)
                    }
                }
                .frame(width: width, height: height)
                .padding(.bottom, 12)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointer = abs(point.x - proxy.size.width / 2) < width / 2 && point.y > proxy.size.height - height * 2.1
                        ? point.x : nil
                case .ended: pointer = nil
                }
            }
        }
        .clipShape(CoveRadius.rect(12))
        .overlay { CoveRadius.rect(12).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private func appIcon(_ index: Int, size: CGFloat, contact: CGFloat?) -> some View {
        let distance = CGFloat(index - apps.count / 2) - ((contact ?? -2) - 0.5) * 10.2 / 1.08
        let influence = max(0, 1 - abs(distance) / 2.15)
        let lift: CGFloat = !reduceMotion && magnification ? min(0.60, max(0, CGFloat(largeSize / max(tileSize, 1) - 1))) : 0
        let scale = 1 + lift * influence * influence
        let shift = min(1, max(-1, distance)) * size * lift * 0.72 * max(0, 1 - abs(distance) / 4)
        let accent = Color(nsColor: DKDockThemeScene.accentColor(for: DKDockFinish(rawValue: style.rawValue)))
        return CoveMiniRealIconView(app: apps[index], size: size)
            .shadow(color: .black.opacity(0.24), radius: 1.2, y: 1)
            .scaleEffect(scale, anchor: .bottom)
            .overlay(alignment: .bottom) {
                if indicators && [0, 1, 3, 6].contains(index) {
                    RoundedRectangle(cornerRadius: style == .minecraft ? 0 : 2)
                        .fill(accent).frame(width: style == .bloom ? 5 : 2.6, height: 2.6)
                        .offset(y: 3.5)
                }
            }
            .offset(x: shift)
            .animation(reduceMotion ? nil : CoveSettingsMotion.move, value: contact)
    }
}

private struct CoveDockGallery: View {
    @ObservedObject var store: CoveSettingsStore
    @State private var hover: CoveDockStyle?
    @State private var preview: CoveDockStyle?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    private var style: CoveDockStyle { preview ?? store.dockFinish }

    var body: some View {
        VStack(spacing: 12) {
            CoveDockStage(style: style, tileSize: store.tileSize, largeSize: store.largeSize,
                          magnification: store.magnification, indicators: store.showIndicators)
                .frame(height: 158)
            LazyVGrid(columns: CoveDockStyle.columns, spacing: 10) {
                ForEach(CoveDockStyle.gallery, id: \.self) { option in
                    choice(option)
                }
            }
            Text(style.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: style)
        }
        .padding(.vertical, 4)
        .task(id: hover) {
            guard let hover else { preview = nil; return }
            // Passing through a row en route to another setting should not cycle scenes.
            do { try await Task.sleep(for: .milliseconds(115)) } catch { return }
            preview = hover
        }
    }

    private func choice(_ option: CoveDockStyle) -> some View {
        let selected = store.dockFinish == option
        return Button {
            guard !selected else { return }
            preview = nil
            store.dockFinish = option
            store.applyAndSave()
        } label: {
            VStack(spacing: 4) {
                Color.clear
                    .aspectRatio(1.54, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            CoveScenery(style: option, miniature: true)
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .scaleEffect(!reduceMotion && hover == option ? 1.09 : 1)
                        }
                    }
                    .clipShape(CoveRadius.rect(8))
                    .overlay { CoveRadius.rect(8).strokeBorder(.primary.opacity(0.13), lineWidth: 0.5) }
                    .padding(3)
                    .overlay {
                        if selected {
                            CoveRadius.rect(11)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                Text(option.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected || hover == option ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: 105)
            .contentShape(Rectangle())
        }
        .buttonStyle(CoveChoiceStyle())
        .onHover { inside in
            if inside { hover = option } else if hover == option { hover = nil }
        }
        .animation(reduceMotion ? nil : CoveSettingsMotion.select, value: store.dockFinish)
        .animation(reduceMotion ? nil : CoveSettingsMotion.move, value: hover)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(option.detail)
    }
}

private struct CoveMiniGroupStyleThumbnail: View {
    let isRadialArc: Bool

    var body: some View {
        CoveMiniMacScreenFrame {
            GeometryReader { geo in
                let cx = geo.size.width * 0.5
                ZStack {
                    if isRadialArc {
                        // 1:1 Cove Radial Arc: 5 real macOS icons arching symmetrically above Dock group tile + era tooltip
                        let arcApps: [CoveMockupRealApp] = [.safari, .notes, .music, .messages, .photos]
                        let anglesDeg: [Double] = [-52, -26, 0, 26, 52]
                        let arcCy = geo.size.height - 26.0
                        let radius: CGFloat = 53.0

                        ForEach(0..<arcApps.count, id: \.self) { idx in
                            let rad = anglesDeg[idx] * .pi / 180.0
                            let px = cx + CGFloat(sin(rad)) * radius
                            let py = arcCy - CGFloat(cos(rad)) * radius
                            let isCenter = (idx == 2)
                            CoveMiniRealIconView(app: arcApps[idx], size: isCenter ? 23.0 : 19.5)
                                .rotationEffect(.degrees(anglesDeg[idx] * 0.42))
                                .position(x: px, y: py)
                        }

                        CoveMiniEraTooltip(text: "Music")
                            .position(x: cx, y: arcCy - radius - 19.5)
                    } else {
                        // 1:1 Cove Glass Grid: authentic 3x3 square container with 9 real macOS icons + 2 page dots
                        let gridApps: [CoveMockupRealApp] = [
                            .mail, .calendar, .notes,
                            .photos, .music, .appStore,
                            .safari, .messages, .settings,
                        ]
                        VStack(spacing: 4.2) {
                            VStack(spacing: 4.0) {
                                ForEach(0..<3, id: \.self) { row in
                                    HStack(spacing: 4.0) {
                                        ForEach(0..<3, id: \.self) { col in
                                            let idx = row * 3 + col
                                            CoveMiniRealIconView(app: gridApps[idx], size: 16.5)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 3.5) {
                                Circle().fill(Color.white.opacity(0.92)).frame(width: 3.0, height: 3.0)
                                Circle().fill(Color.white.opacity(0.35)).frame(width: 3.0, height: 3.0)
                            }
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.top, 6.8)
                        .padding(.bottom, 5.0)
                        .background(CoveMiniEraSurface(cornerRadius: 12.0, isDockFloor: false, darkStrength: 0.54))
                        .shadow(color: .black.opacity(0.44), radius: 7, y: 3)
                        .position(x: cx, y: geo.size.height * 0.45)
                    }

                    // 1:1 Miniature Cove Dock bar anchored at bottom with centered 2x2 App Group tile
                    VStack {
                        Spacer(minLength: 0)
                        HStack(alignment: .top, spacing: 4.2) {
                            CoveMiniRealIconView(app: .finder, size: 14.0, isRunning: true)
                            CoveMiniRealIconView(app: .safari, size: 14.0)
                            CoveMiniRealIconView(app: .appGroup2x2, size: 14.5, isRunning: true)
                            CoveMiniRealIconView(app: .messages, size: 14.0)
                            CoveMiniRealIconView(app: .notes, size: 14.0)
                            Rectangle()
                                .fill(Color.white.opacity(0.30))
                                .frame(width: 0.6, height: 11.5)
                                .padding(.top, 1.2)
                            CoveMiniRealIconView(app: .trash, size: 14.0)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.top, 3.8)
                        .padding(.bottom, 2.5)
                        .background(CoveMiniEraSurface(cornerRadius: 7.0, isDockFloor: true, darkStrength: 0.50))
                        .shadow(color: .black.opacity(0.40), radius: 4, y: 1.5)
                        .padding(.bottom, 4.2)
                    }
                }
            }
        }
    }
}

private struct CoveMiniCalendarStyleThumbnail: View {
    let isInline: Bool

    var body: some View {
        CoveMiniMacScreenFrame {
            if isInline {
                // 1:1 Inline Calendar capsule inside Cove Dock (exact match to real Cove Calendar pill)
                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .center, spacing: 5.0) {
                        CoveMiniRealIconView(app: .finder, size: 20.5, isRunning: true)

                        // Nested 1:1 Calendar glass capsule
                        HStack(spacing: 5.5) {
                            CoveMiniRealIconView(app: .calendar, size: 21.5)

                            HStack(spacing: 4.2) {
                                Capsule()
                                    .fill(Color(red: 0.10, green: 0.56, blue: 1.0))
                                    .frame(width: 2.2, height: 18.0)
                                VStack(alignment: .leading, spacing: 1.6) {
                                    Text("Design Review")
                                        .font(.system(size: 7.4, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.95))
                                        .lineLimit(1)
                                    Text("14:00 · in 25m")
                                        .font(.system(size: 6.0, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.64))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 3.0)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                        }
                        .padding(.leading, 3.5)
                        .padding(.trailing, 4.2)
                        .padding(.vertical, 3.0)
                        .background(CoveMiniEraSurface(cornerRadius: 8.5, isDockFloor: false, darkStrength: 0.44))

                        CoveMiniRealIconView(app: .notes, size: 20.5)

                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 0.6, height: 16.0)

                        CoveMiniRealIconView(app: .trash, size: 20.0)
                    }
                    .padding(.horizontal, 6.8)
                    .padding(.vertical, 4.5)
                    .background(CoveMiniEraSurface(cornerRadius: 10.0, isDockFloor: true, darkStrength: 0.50))
                    .shadow(color: .black.opacity(0.44), radius: 6, y: 2.5)
                    .padding(.bottom, 8.5)
                }
            } else {
                // 1:1 Floating 2-column DKCalendarPeekController popover above real Dock Calendar icon
                VStack(spacing: 0) {
                    Spacer(minLength: 11)

                    HStack(alignment: .top, spacing: 8.0) {
                        // Left mini month grid
                        VStack(alignment: .leading, spacing: 3.0) {
                            Text("Dec 2026")
                                .font(.system(size: 7.0, weight: .bold))
                                .foregroundStyle(Color(red: 1.0, green: 0.34, blue: 0.30))

                            HStack(spacing: 2.8) {
                                ForEach(["M", "T", "W", "T", "F", "S", "S"], id: \.self) { d in
                                    Text(d)
                                        .font(.system(size: 4.4, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .frame(width: 5.6)
                                }
                            }

                            VStack(spacing: 2.8) {
                                ForEach(0..<4, id: \.self) { row in
                                    HStack(spacing: 2.8) {
                                        ForEach(0..<7, id: \.self) { col in
                                            let isToday = (row == 2 && col == 0)
                                            Circle()
                                                .fill(isToday ? Color(red: 1.0, green: 0.27, blue: 0.23) : Color.white.opacity(row == 0 && col < 1 ? 0.16 : 0.64))
                                                .frame(width: isToday ? 5.6 : 3.0, height: isToday ? 5.6 : 3.0)
                                                .frame(width: 5.6, height: 5.6)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(width: 59, alignment: .leading)

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 0.6, height: 52)
                            .padding(.top, 2)

                        // Right Today agenda column
                        VStack(alignment: .leading, spacing: 5.5) {
                            Text("Today")
                                .font(.system(size: 6.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.70))

                            HStack(spacing: 3.5) {
                                Capsule().fill(Color(red: 0.10, green: 0.58, blue: 1.0)).frame(width: 2.0, height: 15.5)
                                VStack(alignment: .leading, spacing: 1.0) {
                                    Text("Design Review")
                                        .font(.system(size: 6.4, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.95))
                                        .lineLimit(1)
                                    Text("14:00 · in 25m")
                                        .font(.system(size: 5.2, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.58))
                                        .lineLimit(1)
                                }
                            }

                            HStack(spacing: 3.5) {
                                Capsule().fill(Color(red: 0.22, green: 0.82, blue: 0.44)).frame(width: 2.0, height: 15.5)
                                VStack(alignment: .leading, spacing: 1.0) {
                                    Text("Team Sync")
                                        .font(.system(size: 6.4, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.90))
                                        .lineLimit(1)
                                    Text("16:30 – 17:15")
                                        .font(.system(size: 5.2, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.54))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(width: 66, alignment: .leading)
                    }
                    .padding(.horizontal, 9.0)
                    .padding(.vertical, 7.2)
                    .background(CoveMiniEraSurface(cornerRadius: 11.0, isDockFloor: false, darkStrength: 0.56))
                    .shadow(color: .black.opacity(0.46), radius: 7, y: 3)

                    Spacer(minLength: 5)

                    HStack(alignment: .top, spacing: 4.2) {
                        CoveMiniRealIconView(app: .finder, size: 14.0, isRunning: true)
                        CoveMiniRealIconView(app: .safari, size: 14.0)
                        CoveMiniRealIconView(app: .calendar, size: 15.0, isRunning: true)
                        CoveMiniRealIconView(app: .messages, size: 14.0)
                        CoveMiniRealIconView(app: .notes, size: 14.0)
                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 0.6, height: 11.5)
                            .padding(.top, 1.2)
                        CoveMiniRealIconView(app: .trash, size: 14.0)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.top, 3.6)
                    .padding(.bottom, 2.4)
                    .background(CoveMiniEraSurface(cornerRadius: 7.0, isDockFloor: true, darkStrength: 0.50))
                    .padding(.bottom, 4.2)
                }
            }
        }
    }
}

private struct CoveMiniWeatherStyleThumbnail: View {
    let isInline: Bool

    var body: some View {
        CoveMiniMacScreenFrame {
            if isInline {
                // 1:1 Inline Weather capsule inside Cove Dock (Weather.app icon + thermal spectrum bar + temp/city)
                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .center, spacing: 5.0) {
                        CoveMiniRealIconView(app: .finder, size: 20.5, isRunning: true)

                        HStack(spacing: 5.2) {
                            CoveMiniRealIconView(app: .weather, size: 21.5)

                            ZStack {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.98, green: 0.56, blue: 0.18), Color(red: 0.34, green: 0.84, blue: 0.72)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(width: 2.6, height: 18.5)
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 4.0, height: 4.0)
                                    .shadow(color: .black.opacity(0.35), radius: 0.6)
                                    .offset(y: -2.8)
                            }

                            VStack(alignment: .leading, spacing: 1.6) {
                                Text("29° · Cloudy")
                                    .font(.system(size: 7.4, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.95))
                                    .lineLimit(1)
                                Text("Ho Chi Minh")
                                    .font(.system(size: 6.0, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.64))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.leading, 3.5)
                        .padding(.trailing, 6.8)
                        .padding(.vertical, 3.0)
                        .background(CoveMiniEraSurface(cornerRadius: 8.5, isDockFloor: false, darkStrength: 0.44))

                        CoveMiniRealIconView(app: .messages, size: 20.5)

                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 0.6, height: 16.0)

                        CoveMiniRealIconView(app: .trash, size: 20.0)
                    }
                    .padding(.horizontal, 6.8)
                    .padding(.vertical, 4.5)
                    .background(CoveMiniEraSurface(cornerRadius: 10.0, isDockFloor: true, darkStrength: 0.50))
                    .shadow(color: .black.opacity(0.44), radius: 6, y: 2.5)
                    .padding(.bottom, 8.5)
                }
            } else {
                // 1:1 Floating 2-column DKWeatherPeekController popover above real Dock Weather icon
                VStack(spacing: 0) {
                    Spacer(minLength: 11)

                    HStack(alignment: .top, spacing: 8.0) {
                        // Left: current conditions + 3 hourly chips
                        VStack(alignment: .leading, spacing: 3.8) {
                            HStack(spacing: 3.5) {
                                Image(systemName: "cloud.sun.fill")
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 10.0))
                                Text("29°")
                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.96))
                            }

                            Text("Ho Chi Minh")
                                .font(.system(size: 5.6, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.66))
                                .lineLimit(1)

                            HStack(spacing: 3.2) {
                                ForEach([("Now", "29°"), ("15h", "30°"), ("16h", "28°")], id: \.0) { hr in
                                    VStack(spacing: 1.2) {
                                        Text(hr.0)
                                            .font(.system(size: 4.3, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.60))
                                        Text(hr.1)
                                            .font(.system(size: 5.2, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(Color.white.opacity(0.94))
                                    }
                                    .frame(width: 18.8, height: 18.8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 3.6, style: .continuous)
                                            .fill(Color.white.opacity(0.11))
                                    )
                                }
                            }
                        }
                        .frame(width: 64, alignment: .leading)

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 0.6, height: 52)
                            .padding(.top, 2)

                        // Right: 3-day thermal spectrum bars
                        VStack(alignment: .leading, spacing: 5.4) {
                            Text("5-Day Forecast")
                                .font(.system(size: 5.8, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.62))

                            ForEach([("Mon", 0.25, 0.85, true), ("Tue", 0.15, 0.72, false), ("Wed", 0.30, 0.92, false)], id: \.0) { day in
                                HStack(spacing: 3.5) {
                                    Text(day.0)
                                        .font(.system(size: 5.4, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.86))
                                        .frame(width: 15.5, alignment: .leading)
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.white.opacity(0.14))
                                            .frame(width: 41, height: 3.4)
                                        Capsule()
                                            .fill(
                                                LinearGradient(
                                                    colors: [Color(red: 0.32, green: 0.84, blue: 0.74), Color(red: 0.98, green: 0.56, blue: 0.20)],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .frame(width: 41 * CGFloat(day.2 - day.1), height: 3.4)
                                            .offset(x: 41 * CGFloat(day.1))
                                        if day.3 {
                                            Circle()
                                                .fill(Color.white)
                                                .frame(width: 4.0, height: 4.0)
                                                .offset(x: 41 * 0.62)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(width: 65, alignment: .leading)
                    }
                    .padding(.horizontal, 9.0)
                    .padding(.vertical, 7.2)
                    .background(CoveMiniEraSurface(cornerRadius: 11.0, isDockFloor: false, darkStrength: 0.56))
                    .shadow(color: .black.opacity(0.46), radius: 7, y: 3)

                    Spacer(minLength: 5)

                    HStack(alignment: .top, spacing: 4.2) {
                        CoveMiniRealIconView(app: .finder, size: 14.0, isRunning: true)
                        CoveMiniRealIconView(app: .safari, size: 14.0)
                        CoveMiniRealIconView(app: .weather, size: 15.0)
                        CoveMiniRealIconView(app: .messages, size: 14.0)
                        CoveMiniRealIconView(app: .notes, size: 14.0)
                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 0.6, height: 11.5)
                            .padding(.top, 1.2)
                        CoveMiniRealIconView(app: .trash, size: 14.0)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.top, 3.6)
                    .padding(.bottom, 2.4)
                    .background(CoveMiniEraSurface(cornerRadius: 7.0, isDockFloor: true, darkStrength: 0.50))
                    .padding(.bottom, 4.2)
                }
            }
        }
    }
}

private struct CoveWeatherCitySearchCard: View {
    @ObservedObject var store: CoveSettingsStore
    @FocusState private var isFocused: Bool
    @State private var hoveredID: String? = nil

    private let quickCities: [(name: String, label: String, lat: Double, lon: Double)] = [
        ("Ho Chi Minh City", "Ho Chi Minh City, Vietnam", 10.8231, 106.6297),
        ("Hanoi", "Hanoi, Vietnam", 21.0285, 105.8542),
        ("Tokyo", "Tokyo, Japan", 35.6762, 139.6503),
        ("Cupertino", "Cupertino, United States", 37.3230, -122.0322),
        ("London", "London, United Kingdom", 51.5072, -0.1276),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Native-style focusable search bar (labelsHidden fixes macOS Form(.grouped) label bug)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isFocused ? Color.accentColor : .secondary)

                TextField("", text: $store.weatherCityQuery, prompt: Text("Search any city…"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($isFocused)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: store.weatherCityQuery) { _, val in
                        store.searchWeatherCity(val, immediate: false)
                    }
                    .onSubmit {
                        store.searchWeatherCity(store.weatherCityQuery, immediate: true)
                    }

                if store.weatherIsSearchingCity {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.78)
                } else if !store.weatherCityQuery.isEmpty {
                    Button {
                        store.weatherCityQuery = ""
                        store.weatherCityResults = []
                        store.weatherCityDidSearchEmpty = false
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.09),
                        lineWidth: isFocused ? 1.2 : 0.75
                    )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                isFocused = true
            }

            if !store.weatherCityResults.isEmpty {
                VStack(spacing: 2) {
                    ForEach(store.weatherCityResults, id: \.displayLabel) { city in
                        let rowID = "\(city.displayLabel):\(city.latitude):\(city.longitude)"
                        let isCurrent = (!store.weatherCustomCity.isEmpty &&
                                         store.weatherCustomCity == city.name &&
                                         abs(store.weatherCustomLatitude - city.latitude) < 0.02)
                        Button {
                            store.selectWeatherCity(city)
                            isFocused = false
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(city.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    let sub = [city.admin1, city.country].compactMap { $0 }.filter { !$0.isEmpty && $0 != city.name }.joined(separator: ", ")
                                    if !sub.isEmpty {
                                        Text(sub)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 8)

                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                } else {
                                    Text(String(format: "%.1f°, %.1f°", city.latitude, city.longitude))
                                        .font(.system(size: 10, weight: .regular).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(hoveredID == rowID ? Color.primary.opacity(0.08) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredID = hovering ? rowID : (hoveredID == rowID ? nil : hoveredID)
                        }
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                        )
                )
            } else if store.weatherCityDidSearchEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text("No matching cities found. Try another spelling.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            } else {
                // Quiet one-click quick city pills when no active search dropdown is open
                HStack(spacing: 6) {
                    ForEach(quickCities, id: \.name) { preset in
                        let selected = (store.weatherCustomCity == preset.name)
                        Button {
                            store.selectPresetCity(name: preset.name, label: preset.label, latitude: preset.lat, longitude: preset.lon)
                            isFocused = false
                        } label: {
                            Text(preset.name == "Ho Chi Minh City" ? "Ho Chi Minh" : preset.name)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.white : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct CoveAppGroupMemberRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let member: CoveAppGroupMemberSnapshot
    let totalCount: Int
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onMoveToDock: () -> Void
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            let appImg = member.path.isEmpty ? nil : NSWorkspace.shared.icon(forFile: member.path)
            if let appImg {
                Image(nsImage: appImg)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: "app.fill")
                    .font(.system(size: 16))
                    .frame(width: 22, height: 22)
                    .foregroundStyle(.secondary)
            }

            Text(member.label)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                rowIconButton(
                    systemName: "chevron.up",
                    help: "Move Up",
                    disabled: member.index == 0,
                    action: onMoveUp
                )
                rowIconButton(
                    systemName: "chevron.down",
                    help: "Move Down",
                    disabled: member.index + 1 >= totalCount,
                    action: onMoveDown
                )
                rowIconButton(
                    systemName: "arrow.up.right",
                    help: "Move Out to Dock",
                    disabled: false,
                    action: onMoveToDock
                )
                rowIconButton(
                    systemName: "xmark",
                    help: "Remove from Group",
                    disabled: false,
                    destructive: true,
                    action: onRemove
                )
            }
            .opacity(isHovering ? 1.0 : 0.42)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.055) : Color.clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }

    private func rowIconButton(
        systemName: String,
        help: String,
        disabled: Bool,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(destructive && isHovering ? Color.red.opacity(0.85) : Color.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.28 : 1.0)
        .help(help)
    }
}

private struct CoveAppGroupEditorCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: CoveAppGroupSnapshot
    @ObservedObject var store: CoveSettingsStore
    @State private var draftName: String
    @State private var isExpanded: Bool = true
    @State private var isHeaderHovering: Bool = false
    @FocusState private var isNameFocused: Bool

    init(group: CoveAppGroupSnapshot, store: CoveSettingsStore) {
        self.group = group
        self.store = store
        _draftName = State(initialValue: group.name)
    }

    private var memberPages: [[CoveAppGroupMemberSnapshot]] {
        let pageSize = max(1, Int(DK_APP_GROUP_PAGE_SIZE))
        guard !group.members.isEmpty else { return [] }
        return stride(from: 0, to: group.members.count, by: pageSize).map { start in
            let end = min(start + pageSize, group.members.count)
            return Array(group.members[start..<end])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Clean native header with inline editable group name pill (labelsHidden fixes Form label split)
            HStack(spacing: 12) {
                if let img = group.icon {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 40, height: 40)
                        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 40, height: 40)
                        .overlay(Image(systemName: "square.grid.2x2").foregroundStyle(.secondary))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        TextField("", text: $draftName, prompt: Text("Group Name"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5, weight: .semibold))
                            .focused($isNameFocused)
                            .onChange(of: draftName) { _, newValue in
                                commitRenameLive(newValue)
                            }
                            .onSubmit {
                                commitRenameFinal()
                                isNameFocused = false
                            }
                            .onChange(of: isNameFocused) { _, focused in
                                if !focused { commitRenameFinal() }
                            }
                            .onChange(of: group.name) { _, newVal in
                                if !isNameFocused && draftName != newVal {
                                    draftName = newVal
                                }
                            }

                        if !isNameFocused {
                            Image(systemName: "pencil")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .opacity(isHeaderHovering ? 0.92 : 0.45)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                isNameFocused
                                    ? Color.primary.opacity(0.085)
                                    : (isHeaderHovering ? Color.primary.opacity(0.055) : Color.primary.opacity(0.03))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isNameFocused
                                    ? Color.accentColor.opacity(0.75)
                                    : (isHeaderHovering ? Color.primary.opacity(0.14) : Color.primary.opacity(0.06)),
                                lineWidth: isNameFocused ? 1.2 : 0.5
                            )
                    )
                    .frame(maxWidth: 196, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isNameFocused = true
                    }
                    .help("Click to rename this App Group. Shown in the Dock hover tooltip.")

                    Text("\(group.members.count) \(group.members.count == 1 ? "app" : "apps") · \(group.pageCount) \(group.pageCount == 1 ? "page" : "pages")")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                }

                Spacer(minLength: 8)

                Picker("", selection: Binding(
                    get: { group.styleRaw },
                    set: { store.setGroupStyle($0, forGroupID: group.id) }
                )) {
                    Text("Default").tag(Int(DKAppGroupOpenStyleDefault.rawValue))
                    Text("Glass Grid").tag(Int(DKAppGroupOpenStyleGlassGrid.rawValue))
                    Text("Radial Arc").tag(Int(DKAppGroupOpenStyleRadialArc.rawValue))
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 106)
                .controlSize(.small)

                Button {
                    store.previewAppGroup(groupID: group.id)
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Preview on Dock")

                Menu {
                    Menu("Add Installed App") {
                        ForEach(availableApps) { app in
                            Button(app.name) {
                                store.addApp(path: app.path, bundleIdentifier: app.bundleIdentifier, name: app.name, toGroupID: group.id)
                            }
                        }
                    }
                    Button("Choose Application…") {
                        store.pickAppFromDiskAndAdd(toGroupID: group.id)
                    }
                    Divider()
                    Button("Ungroup Apps to Dock") {
                        store.ungroupApps(groupID: group.id)
                    }
                    Button("Delete Group", role: .destructive) {
                        store.deleteAppGroup(groupID: group.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Group Actions")

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onHover { isHeaderHovering = $0 }
            .onDisappear { commitRenameFinal() }

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    if memberPages.isEmpty {
                        Text("No apps in this group yet. Add an app below or drag icons onto this group on the Dock.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.03))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                                    )
                            )
                    } else {
                        ForEach(Array(memberPages.enumerated()), id: \.offset) { pageIdx, pageMembers in
                            VStack(alignment: .leading, spacing: 5) {
                                if memberPages.count > 1 {
                                    HStack {
                                        Text("PAGE \(pageIdx + 1)")
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.4)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(pageMembers.count) / \(Int(DK_APP_GROUP_PAGE_SIZE))")
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 4)
                                }

                                VStack(spacing: 0) {
                                    ForEach(Array(pageMembers.enumerated()), id: \.element.id) { rowIdx, member in
                                        CoveAppGroupMemberRow(
                                            member: member,
                                            totalCount: group.members.count,
                                            onMoveUp: {
                                                store.moveApp(inGroupID: group.id, fromIndex: member.index, toIndex: max(0, member.index - 1))
                                            },
                                            onMoveDown: {
                                                store.moveApp(inGroupID: group.id, fromIndex: member.index, toIndex: min(group.members.count - 1, member.index + 1))
                                            },
                                            onMoveToDock: {
                                                store.removeApp(atIndex: member.index, fromGroupID: group.id, pinBackToDock: true)
                                            },
                                            onRemove: {
                                                store.removeApp(atIndex: member.index, fromGroupID: group.id, pinBackToDock: false)
                                            }
                                        )

                                        if rowIdx + 1 < pageMembers.count {
                                            Rectangle()
                                                .fill(Color.primary.opacity(0.065))
                                                .frame(height: 0.5)
                                                .padding(.leading, 42)
                                                .padding(.trailing, 10)
                                        }
                                    }
                                }
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color.primary.opacity(0.032))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.5)
                                        )
                                )
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Menu {
                            ForEach(availableApps) { app in
                                Button(app.name) {
                                    store.addApp(path: app.path, bundleIdentifier: app.bundleIdentifier, name: app.name, toGroupID: group.id)
                                }
                            }
                            Divider()
                            Button("Choose Application…") {
                                store.pickAppFromDiskAndAdd(toGroupID: group.id)
                            }
                        } label: {
                            Label("Add App", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                        )

                        Spacer()

                        Button("Ungroup") {
                            store.ungroupApps(groupID: group.id)
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var availableApps: [CoveInstalledAppOption] {
        let existing = Set(group.members.map { $0.path.lowercased() })
        return store.installedApps.filter { !existing.contains($0.path.lowercased()) }
    }

    private func commitRenameLive(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != group.name {
            store.renameAppGroup(id: group.id, to: trimmed)
        }
    }

    private func commitRenameFinal() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            draftName = group.name
        } else if trimmed != group.name {
            store.renameAppGroup(id: group.id, to: trimmed)
        }
    }
}

// MARK: - Sidebar and search

// NSSearchField keeps text editing active while the user steps through results.
// Delegate commands are scoped to this editor so arrow keys elsewhere stay native.
private struct CoveSettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let move: (Int) -> Void
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.setAccessibilityLabel("Search settings")
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        let coordinator = context.coordinator
        let focus = focusRequest != coordinator.parent.focusRequest
        coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if focus { field.selectText(nil) }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: CoveSettingsSearchField
        init(_ parent: CoveSettingsSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText(), !parent.text.isEmpty else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            default: return false
            }
            return true
        }
    }
}

private struct CoveSidebarLabel: View {
    let tab: CovePreferencesTab
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text(tab.title)
        } icon: {
            icon.frame(width: 20, height: 20)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var icon: some View {
        switch tab {
        case .miniPlayer: CoveMiniRealIconView(app: .music, size: 24)
        case .messages: CoveMiniRealIconView(app: .messages, size: 24)
        case .calendar: CoveMiniRealIconView(app: .calendar, size: 24)
        case .weather: CoveMiniRealIconView(app: .weather, size: 24)
        case .about:
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 24, height: 24)
        case .appearance, .behavior, .appGroups, .permissions:
            let tint: Color = switch tab {
            case .appearance: .indigo
            case .behavior: .blue
            case .appGroups: .orange
            default: .gray
            }
            CoveRadius.rect(5)
                .fill(tint.gradient)
                .overlay {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.bounce, value: !reduceMotion && selected)
                }
        }
    }
}

private struct CovePreferencesSidebar: View {
    @ObservedObject var store: CoveSettingsStore
    @State private var focusRequest = 0
    @State private var activeResult: CovePreferencesSearchEntry?

    private var query: String {
        store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selection: Binding<CovePreferencesSearchEntry?> {
        Binding(
            get: { query.isEmpty ? CovePreferencesSearchEntry(page: store.selectedTab) : activeResult },
            set: { entry in
                guard let entry else { return }
                if query.isEmpty {
                    store.select(entry.tab)
                } else {
                    activeResult = entry
                }
            }
        )
    }

    var body: some View {
        let groups = CoveSearchCatalog.groupedSearch(query)
        VStack(spacing: 0) {
            CoveSettingsSearchField(
                text: $store.searchQuery,
                focusRequest: focusRequest,
                move: { step in moveSelection(by: step, in: groups) },
                submit: {
                    if let activeResult {
                        store.reveal(activeResult)
                    } else if let group = groups.first {
                        activeResult = group.settings.first ?? CovePreferencesSearchEntry(page: group.tab)
                    }
                }
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            sidebarList(groups)
        }
        .background {
            Button("Find") { focusRequest += 1 }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
        .onChange(of: store.searchQuery) { _, _ in activeResult = nil }
        .onChange(of: activeResult) { _, entry in
            if let entry { store.reveal(entry) }
        }
        .onChange(of: store.selectedTab) { _, tab in
            if activeResult?.tab != tab { activeResult = nil }
        }
    }

    private func moveSelection(by step: Int, in groups: [CovePreferencesSearchGroup]) {
        let results = groups.flatMap { [CovePreferencesSearchEntry(page: $0.tab)] + $0.settings }
        guard !results.isEmpty else { return }
        let current = activeResult.flatMap { results.firstIndex(of: $0) } ?? (step > 0 ? -1 : results.count)
        activeResult = results[min(max(current + step, 0), results.count - 1)]
    }

    private func sidebarList(_ groups: [CovePreferencesSearchGroup]) -> some View {
        List(selection: selection) {
            if query.isEmpty {
                ForEach(CovePreferencesTab.groups, id: \.self) { tabs in
                    Section {
                        ForEach(tabs) { tab in
                            CoveSidebarLabel(tab: tab, selected: tab == store.selectedTab)
                                .tag(CovePreferencesSearchEntry(page: tab))
                        }
                    }
                }
            } else {
                ForEach(groups) { group in
                    Section {
                        CoveSidebarLabel(tab: group.tab, selected: group.tab == store.selectedTab)
                            .tag(CovePreferencesSearchEntry(page: group.tab))
                        ForEach(group.settings) { entry in
                            Text(entry.title)
                                .font(.callout)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 28)
                                .help(entry.title)
                                .tag(entry)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if !query.isEmpty && groups.isEmpty {
                Text("No matching settings")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CovePlaybackStatus: View {
    let monitor: DKNowPlayingMonitor
    @State private var snapshot: DKNowPlayingSnapshot?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let artwork = snapshot?.artworkImage {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(CoveRadius.rect(8))
                } else {
                    CoveMiniRealIconView(app: .music, size: 64)
                }
            }
            .frame(width: 64, height: 64)
            .id(snapshot?.trackIdentityKey)
            .transition(.opacity)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot?.displayTitle ?? "Now Playing").font(.headline).lineLimit(2)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if let snapshot {
                Label {
                    Text(snapshot.playing ? "Playing" : "Paused")
                } icon: {
                    Image(systemName: snapshot.playing ? "waveform" : "pause.fill")
                        .symbolEffect(.variableColor.iterative, isActive: snapshot.playing && !reduceMotion)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
        }
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: snapshot?.trackIdentityKey)
        .onReceive(monitor.publisher(for: \.currentSnapshot)) { current in
            snapshot = current?.hasVisibleMetadata == true ? current : nil
        }
        .settingAnchor("Now Playing")
    }

    private var subtitle: String {
        guard let snapshot else { return "Play audio in an app to see track details." }
        return snapshot.artist.isEmpty ? (snapshot.preferredBundleIdentifier ?? "Now Playing") : snapshot.artist
    }
}

// MARK: - About and updates

private struct CoveAboutSettingsView: View {
    @ObservedObject var store: CoveSettingsStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveringIcon = false
    @State private var autoCheckUpdates: Bool = DKSparkleUpdater.shared().automaticallyChecksForUpdates
    @State private var autoDownloadUpdates: Bool = DKSparkleUpdater.shared().automaticallyDownloadsUpdates

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 4) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 86, height: 86)
                        .scaleEffect(hoveringIcon && !reduceMotion ? 1.08 : 1)
                        .animation(reduceMotion ? nil : CoveSettingsMotion.select, value: hoveringIcon)
                        .onHover { hoveringIcon = $0 }
                        .accessibilityHidden(true)
                    Text("Cove").font(.title.bold())
                    Text(appVersion).foregroundStyle(.secondary).textSelection(.enabled)
                    Link("williamcachamwri", destination: URL(string: "https://github.com/williamcachamwri")!)
                        .font(.callout)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                LabeledContent("Architecture", value: "C · Objective-C · Zig · Metal · SwiftUI")
            }

            Section("Software Updates") {
                Toggle("Automatically check for updates", isOn: $autoCheckUpdates)
                    .onChange(of: autoCheckUpdates) { _, value in
                        DKSparkleUpdater.shared().automaticallyChecksForUpdates = value
                    }
                Toggle("Automatically download updates", isOn: $autoDownloadUpdates)
                    .onChange(of: autoDownloadUpdates) { _, value in
                        DKSparkleUpdater.shared().automaticallyDownloadsUpdates = value
                    }
                Button("Check for Updates…") { DKSparkleUpdater.shared().checkForUpdates() }
                    .settingAnchor("Software Updates")
            }

            Section("Setup") {
                CoveSettingRow(title: "Guided Setup") {
                    Button("Open Onboarding") { store.controller?.onRequestOpenOnboarding?() }
                }
                CoveSettingRow(title: "macOS Dock Layout") {
                    Button("Import Layout") {
                        if let ctrl = store.controller {
                            _ = ctrl.actions.execute(DKMenuCommandImportFromDock, for: nil)
                            store.syncFromController()
                        }
                    }
                }
            }

            Section("Support") {
                Link("GitHub Repository", destination: URL(string: "https://github.com/williamcachamwri/Cove")!)
                Link("Report an Issue", destination: URL(string: "https://github.com/williamcachamwri/Cove/issues")!)
                Button("Desktop & Dock Settings…") {
                    store.openSystemSettings("x-apple.systempreferences:com.apple.Desktop-Settings.extension")
                }
            }
        }
        .settingsForm()
        .onAppear {
            autoCheckUpdates = DKSparkleUpdater.shared().automaticallyChecksForUpdates
            autoDownloadUpdates = DKSparkleUpdater.shared().automaticallyDownloadsUpdates
        }
    }
}

// MARK: - Preferences

struct CovePreferencesView: View {
    @ObservedObject var store: CoveSettingsStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            CovePreferencesSidebar(store: store)
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 220)
        } detail: {
            ScrollViewReader { proxy in
                ZStack {
                    detailPage
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 5)),
                                                removal: .opacity))
                }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.selectedTab)
                    .environment(\.coveHighlightedSetting, store.highlightedSetting)
                    .onChange(of: store.revealRequest) { _, request in
                        guard let request else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            guard store.revealRequest == request else { return }
                            if request.scrolls {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(request.title, anchor: .center)
                                }
                            }
                            store.didReveal(request)
                        }
                    }
            }
            .navigationTitle(store.selectedTab.title)
            .navigationSplitViewColumnWidth(min: 460, ideal: 600)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        store.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!store.canGoBack)
                    .help("Back")
                    .keyboardShortcut("[", modifiers: .command)

                    Button {
                        store.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!store.canGoForward)
                    .help("Forward")
                    .keyboardShortcut("]", modifiers: .command)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: CoveSettingsBridge.minimumContentSize.width,
               minHeight: CoveSettingsBridge.minimumContentSize.height)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshLiveStatus()
            // ZApps also exposes this switch in its own menu.
            if let enabled = store.controller?.model.preferences.zappsTrackpadPinchEnabled,
               store.zappsTrackpadPinchEnabled != enabled {
                store.zappsTrackpadPinchEnabled = enabled
            }
        }
    }

    @ViewBuilder
    private var detailPage: some View {
        Group {
            switch store.selectedTab {
            case .appearance:
                appearancePage
            case .behavior:
                behaviorPage
            case .appGroups:
                appGroupsPage
            case .miniPlayer:
                miniPlayerPage
            case .messages:
                messagesPage
            case .calendar:
                calendarPage
            case .weather:
                weatherPage
            case .permissions:
                permissionsPage
            case .about:
                CoveAboutSettingsView(store: store)
            }
        }
        .id(store.selectedTab)
    }

    // MARK: - Appearance

    private var appearancePage: some View {
        Form {
            Section("Dock Style") {
                CoveDockGallery(store: store)
                    .settingAnchor("Dock Style")
            }

            Section("Position & Size") {
                Picker("Position on Screen", selection: $store.orientation) {
                    Text("Left").tag(1)
                    Text("Bottom").tag(0)
                    Text("Right").tag(2)
                }
                .pickerStyle(.segmented)
                .onChange(of: store.orientation) { _, _ in store.applyAndSave() }
                .settingAnchor("Position on Screen")

                CoveSettingRow(title: "Display") {
                    Picker("Display", selection: $store.displayPlacementSelection) {
                        Text("Roam Between Displays").tag("roam")
                        Text("Primary Display").tag("primary")
                        Text("Follow Active Display").tag("active")
                        if !store.connectedDisplays.isEmpty {
                            Divider()
                            ForEach(store.connectedDisplays) { disp in
                                Text(disp.isPrimary ? "\(disp.name) (Primary)" : disp.name)
                                    .tag("pin:\(disp.id)")
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .help("Move the pointer to the bottom edge of a display to move Cove there.")
                    .onChange(of: store.displayPlacementSelection) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(title: "Icon Size") {
                    CoveValueSlider(title: "Icon Size", value: $store.tileSize,
                                    range: store.minimumInteractiveTileSize...128, save: store.applyAndSave)
                        .help(store.hasActiveInlinePills
                            ? "Inline widgets need at least 40 pt. Option-drag the Dock divider to resize in 16 pt steps."
                            : "Option-drag the Dock divider to resize in 16 pt steps.")
                }

                CoveToggle("Magnification", isOn: $store.magnification)
                    .onChange(of: store.magnification) { _, _ in store.applyAndSave() }

                if store.magnification {
                    CoveSettingRow(title: "Magnified Size") {
                        CoveValueSlider(title: "Magnified Size", value: $store.largeSize,
                                        range: 44...128, save: store.applyAndSave)
                    }
                }

                CoveToggle("Automatically hide and show the Dock", isOn: $store.autohide)
                    .onChange(of: store.autohide) { _, _ in store.applyAndSave() }
            }

            Section("Indicators & Apps") {
                CoveToggle("Show indicators for open apps", isOn: $store.showIndicators)
                    .onChange(of: store.showIndicators) { _, _ in store.applyAndSave() }

                CoveToggle("Show suggested and recent apps", isOn: $store.showRecents)
                    .onChange(of: store.showRecents) { _, _ in store.applyAndSave() }

                CoveToggle("Dim hidden application icons", isOn: $store.showHidden)
                    .onChange(of: store.showHidden) { _, _ in store.applyAndSave() }

                CoveToggle("Festive Finder icon", isOn: $store.festiveFinderIcon)
                    .onChange(of: store.festiveFinderIcon) { _, _ in store.applyAndSave() }
            }

            Section("Dock Profiles") {
                CoveSettingRow(title: "Active Profile") {
                    HStack(spacing: 8) {
                        Picker("Active Profile", selection: Binding(
                            get: { store.activeProfileName },
                            set: { store.switchDockProfile(to: $0) }
                        )) {
                            ForEach(store.availableProfiles, id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 150)

                        if store.activeProfileName != "Default" {
                            Button(role: .destructive) {
                                store.deleteActiveProfile()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("Delete current profile")
                            .help("Delete current profile")
                        }
                    }
                }

                CoveSettingRow(title: "Save Current Layout") {
                    HStack(spacing: 6) {
                        TextField("Profile name", text: $store.newProfileDraftName, prompt: Text("Profile name"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 145)
                            .onSubmit { store.saveCurrentAsProfile() }
                        Button("Save") {
                            store.saveCurrentAsProfile()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .settingsForm()
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.magnification)
        .onAppear {
            store.refreshConnectedDisplays()
        }
    }

    // MARK: - App Groups

    private var appGroupsPage: some View {
        Form {
            Section("Opening Style") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Group Style")
                        Text("You can choose a different style for each group.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 16) {
                        CoveVisualOptionTile(
                            title: "Glass Grid",
                            isSelected: store.appGroupStyle == Int(DKAppGroupOpenStyleGlassGrid.rawValue),
                            size: CGSize(width: 218, height: 136)
                        ) {
                            store.appGroupStyle = Int(DKAppGroupOpenStyleGlassGrid.rawValue)
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniGroupStyleThumbnail(isRadialArc: false)
                        }

                        CoveVisualOptionTile(
                            title: "Radial Arc",
                            isSelected: store.appGroupStyle == Int(DKAppGroupOpenStyleRadialArc.rawValue),
                            size: CGSize(width: 218, height: 136)
                        ) {
                            store.appGroupStyle = Int(DKAppGroupOpenStyleRadialArc.rawValue)
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniGroupStyleThumbnail(isRadialArc: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.vertical, 4)
                .settingAnchor("Default Group Style")

                Text("Drag one app onto another in the Dock to group them. Each page holds up to nine apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(store.appGroups.isEmpty ? "No groups yet" : "\(store.appGroups.count) \(store.appGroups.count == 1 ? "group" : "groups") on Dock")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        store.createNewAppGroup()
                    } label: {
                        Label("New Group", systemImage: "plus")
                    }
                    .controlSize(.small)
                }
                .settingAnchor("Dock Groups")

                ForEach(store.appGroups) { group in
                    CoveAppGroupEditorCard(group: group, store: store)
                }
            } header: {
                Text("Dock Groups")
            }
        }
        .settingsForm()
        .onAppear {
            store.refreshAppGroups()
        }
    }

    // MARK: - Behavior Tab

    private var behaviorPage: some View {
        Form {
            Section("App Launcher (ZApps)") {
                CoveToggle("Use ZApps as the app launcher", isOn: $store.useZAppsLauncher)
                    .onChange(of: store.useZAppsLauncher) { _, enabled in
                        store.applyAndSave()
                        if enabled {
                            store.controller?.model.ensureAppsLauncherTileBesideFinder()
                            store.controller?.relayoutImmediate()
                        }
                    }

                if store.useZAppsLauncher {
                    CoveToggle(
                        "Trackpad pinch",
                        description: "Pinch with four or five fingers to open ZApps. Spread to close.",
                        isOn: Binding(
                            get: { store.zappsTrackpadPinchEnabled },
                            set: {
                                store.zappsTrackpadPinchEnabled = $0
                                store.applyAndSave()
                            }
                        )
                    )

                    CoveSettingRow(title: "Open ZApps") {
                        HStack(spacing: 12) {
                            Text("⌥Space").foregroundStyle(.secondary)
                            Button("Open") { store.controller?.zappsController.toggle() }
                        }
                    }
                }
            }

            Section("System HUD") {
                CoveToggle("Show system controls in the Dock", description: "Show volume and brightness changes in the Dock.", isOn: $store.showBezelHUD)
                    .onChange(of: store.showBezelHUD) { _, _ in store.applyAndSave() }

                if store.showBezelHUD {
                    CoveToggle("Input source & Caps Lock", isOn: $store.bezelHUDInputAndCapsLock)
                        .onChange(of: store.bezelHUDInputAndCapsLock) { _, _ in store.applyAndSave() }

                    CoveToggle("Bluetooth & battery events", isOn: $store.bezelHUDBluetoothAndBattery)
                        .onChange(of: store.bezelHUDBluetoothAndBattery) { _, _ in store.applyAndSave() }

                    CoveToggle("Show microphone controls", description: "Show a mute button while the microphone is in use.", isOn: $store.bezelHUDLiveMic)
                        .onChange(of: store.bezelHUDLiveMic) { _, _ in store.applyAndSave() }

                    CoveToggle("Downloads & Finder progress", isOn: $store.bezelHUDDownloadsActivity)
                        .onChange(of: store.bezelHUDDownloadsActivity) { _, _ in store.applyAndSave() }

                    CoveToggle("External display DDC/CI", description: "Adjust brightness and volume on supported displays.", isOn: $store.externalDisplayDDCEnabled)
                        .onChange(of: store.externalDisplayDDCEnabled) { _, _ in store.applyAndSave() }

                    CoveSettingRow(title: "Preview System HUD") {
                        Menu("Preview") {
                            Button("Volume", action: store.triggerBezelHUDVolumePreview)
                            Button("Brightness", action: store.triggerBezelHUDBrightnessPreview)
                            Button("Input Source", action: store.triggerBezelHUDInputPreview)
                            Button("Microphone", action: store.triggerBezelHUDMicPreview)
                        }
                        .fixedSize()
                    }
                }
            }

            Section("Dock Tools") {
                CoveToggle("Hover window previews", isOn: $store.showWindowPreviews)
                    .onChange(of: store.showWindowPreviews) { _, _ in store.applyAndSave() }

                CoveToggle("Show Drop Shelf when dragging files", description: "Hold files here while switching apps or Spaces.", isOn: $store.showDropShelf)
                    .onChange(of: store.showDropShelf) { _, _ in store.applyAndSave() }

                CoveToggle("Open folder stacks on hover", isOn: $store.stackHoverToOpen)
                    .onChange(of: store.stackHoverToOpen) { _, _ in store.applyAndSave() }

                CoveSettingRow(title: "Privacy Shield") {
                    Picker("Privacy Shield", selection: $store.privacyShieldMode) {
                        Text("Off").tag(Int(DKPrivacyShieldModeOff.rawValue))
                        Text("Auto When Screen Shared").tag(Int(DKPrivacyShieldModeAutoWhenScreenShared.rawValue))
                        Text("Always On").tag(Int(DKPrivacyShieldModeAlwaysOn.rawValue))
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .help("Hide sender names and event titles while sharing your screen. Hold Option to reveal them.")
                    .onChange(of: store.privacyShieldMode) { _, _ in store.applyAndSave() }
                }
            }

            Section("Window Minimize") {
                CoveSettingRow(title: "Minimize Effect") {
                    Picker("Minimize Effect", selection: $store.minimizeEffect) {
                        Text("Genie").tag(0)
                        Text("Scale").tag(1)
                        Text("Suck").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: store.minimizeEffect) { _, _ in store.applyAndSave() }
                }

                CoveToggle("Minimize windows into app icon", isOn: $store.minimizeToApp)
                    .onChange(of: store.minimizeToApp) { _, _ in store.applyAndSave() }
            }

            Section("Autohide & Motion") {
                CoveToggle("Hide the macOS Dock while Cove is running", description: "Restore the system Dock when Cove quits.", isOn: $store.suppressStockDock)
                    .onChange(of: store.suppressStockDock) { _, _ in store.applyAndSave() }

                CoveToggle("Automatically hide and show Cove", isOn: $store.autohide)
                    .onChange(of: store.autohide) { _, _ in store.applyAndSave() }

                CoveToggle("Auto-hide in fullscreen", isOn: $store.hideInFullscreen)
                    .onChange(of: store.hideInFullscreen) { _, _ in store.applyAndSave() }

                CoveToggle("Launch Cove at login", isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                ))

                if let err = store.launchAtLoginError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }

                if store.autohide {
                    CoveSettingRow(title: "Auto-Hide Delay") {
                        CoveValueSlider(title: "Auto-Hide Delay", value: $store.autohideDelay,
                                        range: 0...1, step: 0.05, save: store.applyAndSave)
                    }
                }

                CoveToggle("Animate opening applications", isOn: $store.launchAnimation)
                    .onChange(of: store.launchAnimation) { _, _ in store.applyAndSave() }

                CoveToggle("Glass Ripple", description: "Move a reflection across the Dock with the pointer.", isOn: $store.glassRipple)
                    .onChange(of: store.glassRipple) { _, _ in store.applyAndSave() }

                CoveToggle("Enlarge icons when clicked", isOn: $store.pressScale)
                    .onChange(of: store.pressScale) { _, _ in store.applyAndSave() }
            }
        }
        .settingsForm()
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.useZAppsLauncher)
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.showBezelHUD)
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.autohide)
    }

    // MARK: - Mini Player Tab

    private var miniPlayerPage: some View {
        Form {
            Section("Inline Now Playing") {
                CoveToggle("Show Mini Player in Dock", description: "Show playback controls when an app is playing media.", isOn: $store.showMiniPlayer)
                    .onChange(of: store.showMiniPlayer) { _, _ in store.applyAndSave() }

                if let monitor = store.controller?.nowPlayingMonitor {
                    CovePlaybackStatus(monitor: monitor)
                }
            }
        }
        .settingsForm()
    }

    // MARK: - Messages Tab

    private var messagesPage: some View {
        Form {
            Section("Unread Contact Avatars") {
                CoveToggle("Show unread Messages in the Dock", description: "Show sender photos beside the Messages icon.", isOn: $store.showMessagesPill)
                    .onChange(of: store.showMessagesPill) { _, _ in store.applyAndSave() }

                CoveSettingRow(title: "Maximum Avatars") {
                    Picker("Maximum Avatars", selection: $store.maxMessagesAvatars) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: store.maxMessagesAvatars) { _, _ in
                        store.applyAndSave()
                        if store.previewMessagesPill {
                            store.toggleMessagesPreview(true)
                        }
                    }
                }

                CoveToggle("Preview unread messages in the Dock", description: "Use sample contacts.", isOn: Binding(
                    get: { store.previewMessagesPill },
                    set: { store.toggleMessagesPreview($0) }
                ))
            }

            Section("Data Access") {
                permissionRow(
                    icon: "externaldrive.fill.badge.checkmark",
                    name: "Full Disk Access",
                    description: "Check for unread messages with read-only access.",
                    granted: store.fullDiskAccessGranted,
                    actionTitle: store.fullDiskAccessGranted ? "Open Settings" : "Grant",
                    action: store.openFullDiskAccess
                )

                permissionRow(
                    icon: "person.crop.circle.fill",
                    name: "Contacts",
                    description: "Show sender names and photos in Messages.",
                    granted: store.contactsGranted,
                    actionTitle: (store.contactsGranted || store.contactsAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestContacts
                )
            }
        }
        .settingsForm()
    }

    // MARK: - Calendar

    private var calendarPage: some View {
        Form {
            Section("Calendar Integration") {
                CoveToggle("Enable Calendar widget", isOn: $store.showCalendarWidget)
                    .onChange(of: store.showCalendarWidget) { _, _ in store.applyAndSave() }

                if store.showCalendarWidget {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Display Style")
                        HStack(spacing: 16) {
                            CoveVisualOptionTile(
                                title: "Hover Popover",
                                isSelected: store.calendarDisplayStyle == Int(DKCalendarDisplayStylePopover.rawValue),
                                size: CGSize(width: 218, height: 136)
                            ) {
                                store.calendarDisplayStyle = Int(DKCalendarDisplayStylePopover.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniCalendarStyleThumbnail(isInline: false)
                            }

                            CoveVisualOptionTile(
                                title: "Inline in Dock",
                                isSelected: store.calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue),
                                size: CGSize(width: 218, height: 136)
                            ) {
                                store.calendarDisplayStyle = Int(DKCalendarDisplayStyleInlineDock.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniCalendarStyleThumbnail(isInline: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(.vertical, 4)
                    .settingAnchor("Display Style")

                    Text(store.calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue)
                         ? "Show your next event beside Calendar. Click it to see your schedule."
                         : "Hover over Calendar or swipe up on its icon to see your schedule.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if store.showCalendarWidget {
                Section("Display Details") {
                    CoveToggle("Show event countdown", isOn: $store.calendarShowCountdown)
                        .onChange(of: store.calendarShowCountdown) { _, _ in store.applyAndSave() }

                    CoveToggle("Show lunar date", isOn: $store.calendarShowLunarDate)
                        .onChange(of: store.calendarShowLunarDate) { _, _ in store.applyAndSave() }

                    CoveToggle("Preview sample events on Dock", isOn: Binding(
                        get: { store.previewCalendarEvents },
                        set: { store.toggleCalendarPreview($0) }
                    ))
                }
            }

            Section("Data Access") {
                permissionRow(
                    icon: "calendar.badge.clock",
                    name: "Calendar",
                    description: "Show upcoming events and meeting links.",
                    granted: store.calendarGranted,
                    actionTitle: (store.calendarGranted || store.calendarAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestCalendar
                )
            }
        }
        .settingsForm()
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.showCalendarWidget)
        .onAppear {
            store.refreshLiveStatus()
        }
    }

    // MARK: - Weather

    private var weatherPage: some View {
        Form {
            Section("Weather Integration") {
                CoveToggle("Enable Weather widget", isOn: $store.showWeatherWidget)
                    .onChange(of: store.showWeatherWidget) { _, _ in store.applyAndSave() }

                if store.showWeatherWidget {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Display Style")
                        HStack(spacing: 16) {
                            CoveVisualOptionTile(
                                title: "Hover Popover",
                                isSelected: store.weatherDisplayStyle == Int(DKWeatherDisplayStylePopover.rawValue),
                                size: CGSize(width: 218, height: 136)
                            ) {
                                store.weatherDisplayStyle = Int(DKWeatherDisplayStylePopover.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniWeatherStyleThumbnail(isInline: false)
                            }

                            CoveVisualOptionTile(
                                title: "Inline in Dock",
                                isSelected: store.weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue),
                                size: CGSize(width: 218, height: 136)
                            ) {
                                store.weatherDisplayStyle = Int(DKWeatherDisplayStyleInlineDock.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniWeatherStyleThumbnail(isInline: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(.vertical, 4)
                    .settingAnchor("Display Style")

                    Text(store.weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue)
                         ? "Show current conditions in the Dock. Click to see the forecast."
                         : "Hover over Weather or scroll up on its icon to see the forecast.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if store.showWeatherWidget {
                Section("Forecast & Location") {
                    CoveSettingRow(title: "Temperature Unit") {
                        Picker("Temperature Unit", selection: $store.weatherTempUnit) {
                            Text("Auto").tag(Int(DKWeatherTempUnitAuto.rawValue))
                            Text("°C").tag(Int(DKWeatherTempUnitCelsius.rawValue))
                            Text("°F").tag(Int(DKWeatherTempUnitFahrenheit.rawValue))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: store.weatherTempUnit) { _, _ in
                            store.applyAndSave()
                            store.refreshLiveStatus()
                        }
                    }

                    CoveSettingRow(
                        title: "Location",
                        description: store.weatherLiveSummary
                    ) {
                        Picker("Location", selection: $store.weatherUseCustomCity) {
                            Text("Automatic").tag(false)
                            Text("Custom City").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 190)
                        .onChange(of: store.weatherUseCustomCity) { _, useCustom in
                            if !useCustom {
                                store.applyAndSave()
                                store.refreshLiveStatus()
                            }
                        }
                    }

                    if store.weatherUseCustomCity {
                        CoveWeatherCitySearchCard(store: store)
                    }

                    CoveToggle("Preview sample weather in the Dock", isOn: Binding(
                        get: { store.previewWeather },
                        set: { store.toggleWeatherPreview($0) }
                    ))
                }
            }

            Section("Data Access") {
                permissionRow(
                    icon: "location.fill",
                    name: "Location Services",
                    description: "Find local weather automatically. You can also choose a city.",
                    granted: store.locationGranted,
                    actionTitle: (store.locationGranted || store.locationAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestLocation
                )
            }
        }
        .settingsForm()
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.showWeatherWidget)
        .animation(reduceMotion ? nil : CoveSettingsMotion.swap, value: store.weatherUseCustomCity)
        .onAppear {
            store.refreshLiveStatus()
        }
    }

    // MARK: - Permissions

    private var permissionsPage: some View {
        Form {
            Section("Window Management") {
                permissionRow(
                    icon: "hand.raised.fill",
                    name: "Accessibility",
                    description: "Manage window minimization and playback controls.",
                    granted: store.accessibilityGranted,
                    actionTitle: store.accessibilityGranted ? "Open Settings" : "Grant",
                    action: store.openAccessibility
                )

                permissionRow(
                    icon: "rectangle.inset.filled.and.person.filled",
                    name: "Screen Recording",
                    description: "Capture windows for previews and minimize animations.",
                    granted: store.screenRecordingGranted,
                    actionTitle: store.screenRecordingGranted ? "Open Settings" : "Grant",
                    action: store.openScreenRecording
                )
            }

            Section("Widgets") {
                permissionRow(
                    icon: "externaldrive.fill.badge.checkmark",
                    name: "Full Disk Access",
                    description: "Check for unread messages with read-only access.",
                    granted: store.fullDiskAccessGranted,
                    actionTitle: store.fullDiskAccessGranted ? "Open Settings" : "Grant",
                    action: store.openFullDiskAccess
                )

                permissionRow(
                    icon: "calendar.badge.clock",
                    name: "Calendar",
                    description: "Show upcoming events and meeting links.",
                    granted: store.calendarGranted,
                    actionTitle: (store.calendarGranted || store.calendarAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestCalendar
                )

                permissionRow(
                    icon: "location.fill",
                    name: "Location Services",
                    description: "Find local weather automatically. You can also choose a city.",
                    granted: store.locationGranted,
                    actionTitle: (store.locationGranted || store.locationAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestLocation
                )

                permissionRow(
                    icon: "person.crop.circle.fill",
                    name: "Contacts",
                    description: "Show sender names and photos in Messages.",
                    granted: store.contactsGranted,
                    actionTitle: (store.contactsGranted || store.contactsAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestContacts
                )

                HStack {
                    Spacer()
                    Button {
                        store.refreshLiveStatus()
                    } label: {
                        HStack(spacing: 4) {
                            if store.isCheckingPermissions {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Refresh Status")
                        }
                    }
                    .controlSize(.regular)
                    .disabled(store.isCheckingPermissions)
                }
                .padding(.top, 4)
            }
        }
        .settingsForm()
        .onAppear {
            store.refreshLiveStatus()
        }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            if store.selectedTab == .permissions {
                store.refreshLiveStatus()
            }
        }
    }

    private func permissionRow(
        icon: String,
        name: String,
        description: String,
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium)
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: granted ? "checkmark.circle.fill" : "minus.circle")
                .font(.body.weight(.medium))
                .foregroundStyle(granted ? Color.green : .secondary)
                .contentTransition(.symbolEffect(.replace))
                .animation(reduceMotion ? nil : CoveSettingsMotion.select, value: granted)
                .accessibilityLabel(granted ? "Granted" : "Not granted")
                .help(granted ? "Granted" : "Not granted")
            Button(action: action) {
                Text(actionTitle).frame(minWidth: 88)
            }
            .accessibilityLabel("\(actionTitle) – \(name)")
        }
        .settingAnchor(name)
    }
}

// MARK: - Objective-C bridge

/// Custom NSWindow for Cove Settings that routes all minimize triggers (yellow dot, Cmd+M,
/// Window -> Minimize, titlebar double-click) directly into Cove's Metal Genie engine instead of stock Dock.app.
private final class CoveSettingsWindow: NSWindow {
    weak var dockController: DKDockBarController?

    override func miniaturize(_ sender: Any?) {
        if let ctrl = dockController {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if ctrl.windowMinimizeManager.minimize(
                inProcessWindow: self,
                shiftHeld: flags.contains(.shift),
                controlHeld: flags.contains(.control),
                optionHeld: flags.contains(.option),
                commandHeld: flags.contains(.command)
            ) {
                return
            }
        }
        super.miniaturize(sender)
    }
}

@MainActor
@objc(CoveSettingsBridge)
public final class CoveSettingsBridge: NSObject, NSWindowDelegate {
    @objc public static let shared = CoveSettingsBridge()

    private var window: NSWindow?
    private var store: CoveSettingsStore?

    @objc public var isWindowCreated: Bool { window != nil }

    static let defaultContentSize = CGSize(width: 800, height: 620)
    static let minimumContentSize = CGSize(width: 700, height: 520)

    @objc public func show(withDockController controller: DKDockBarController) {
        let s: CoveSettingsStore
        if let existing = self.store {
            existing.controller = controller
            existing.syncFromController()
            s = existing
        } else {
            s = CoveSettingsStore(controller: controller)
            self.store = s
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let win = self.window ?? makeWindow(store: s)
        if self.window == nil {
            win.center()
            win.setFrameAutosaveName("CoveSettings")
        }
        (win as? CoveSettingsWindow)?.dockController = controller
        self.window = win
        if win.windowNumber > 0 {
            let wid = CGWindowID(win.windowNumber)
            if controller.windowMinimizeManager.entry(forWindowID: wid) != nil {
                controller.windowMinimizeManager.restoreMinimizedWindow(withID: wid, shiftHeld: false, controlHeld: false)
                return
            }
        }
        controller.windowMinimizeManager.removeMinimizedEntry(forInProcessWindow: win, animated: true)
        win.makeKeyAndOrderFront(nil)
    }

    @objc public func selectTabIndex(_ index: Int) {
        let all = CovePreferencesTab.allCases
        guard index >= 0 && index < all.count else { return }
        store?.select(all[index], recordHistory: true)
    }

    @objc public func createForTesting(withDockController controller: DKDockBarController) -> NSWindow {
        let s = CoveSettingsStore(controller: controller)
        self.store = s
        let win = makeWindow(store: s)
        self.window = win
        return win
    }

    private func makeWindow(store: CoveSettingsStore) -> NSWindow {
        let win = CoveSettingsWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.dockController = store.controller
        win.title = store.selectedTab.title
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.level = .normal
        win.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        win.contentMinSize = Self.minimumContentSize
        win.titlebarAppearsTransparent = false
        win.toolbarStyle = .unified
        win.titlebarSeparatorStyle = .automatic
        win.contentView = NSHostingView(rootView: CovePreferencesView(store: store))
        return win
    }

    public func windowWillClose(_ notification: Notification) {
        if let store, store.previewMessagesPill {
            store.toggleMessagesPreview(false)
        }
        if let store, store.previewCalendarEvents {
            store.toggleCalendarPreview(false)
        }
        if let store, store.previewWeather {
            store.toggleWeatherPreview(false)
        }
        if let win = self.window {
            store?.controller?.windowMinimizeManager.removeMinimizedEntry(forInProcessWindow: win, animated: false)
        }
        DispatchQueue.main.async { [weak self] in
            if !CoveOnboardingBridge.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
            if let win = self?.window, !win.isVisible {
                win.contentView = nil
                win.delegate = nil
                self?.window = nil
            }
        }
    }
}
