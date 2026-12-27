import AppKit
import Contacts
import EventKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Snapzy 1:1 Radius & Shared Geometry Tokens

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
/// above the sweeping cove basin arc). Shared by the About sidebar tile and Welcome bloom.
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

// MARK: - Snapzy 1:1 Icon Tint & Glossy Dark Squircle Tile

/// Exact Snapzy `PreferencesIconTint`: pastel-band hue gradient washed toward white at the top
/// and settling into rich chroma at the bottom on a near-black glossy squircle tile.
struct CovePreferencesIconTint: Equatable {
    var hue: Double
    var saturation: Double = 0.60

    static let blue = CovePreferencesIconTint(hue: 214)
    static let periwinkle = CovePreferencesIconTint(hue: 238)
    static let graphite = CovePreferencesIconTint(hue: 225, saturation: 0.07)

    static var silver: LinearGradient {
        LinearGradient(
            colors: [Color(white: 0.98), Color(white: 0.76)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(hue: wrapped(hue - 3), saturation: saturation * 0.55, brightness: 1.0),
                Color(hue: wrapped(hue + 3), saturation: saturation, brightness: 0.86),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func wrapped(_ degrees: Double) -> Double {
        (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
    }
}

/// Exact Snapzy `PreferencesIconTile`: near-black glossy tile (`0.18 → 0.05`) with top-lit white
/// hairline rim on `22pt` sidebar rows and 4-stop Icon Composer specular rim on large heroes.
struct CovePreferencesIconTile<Glyph: View>: View {
    var size: CGFloat
    var tint: CovePreferencesIconTint = .blue
    var duotone = false
    @ViewBuilder let glyph: () -> Glyph

    private var isLarge: Bool { size > 36 }

    var body: some View {
        let shape = isLarge ? CoveRadius.rect(size * 0.24) : CoveRadius.controlRect(forHeight: size)
        styledGlyph
            .frame(width: size, height: size)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [Color(white: 0.18), Color(white: 0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                if isLarge {
                    specularRim(shape)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            }
    }

    @ViewBuilder
    private var styledGlyph: some View {
        if duotone {
            glyph().foregroundStyle(CovePreferencesIconTint.silver, tint.gradient)
        } else {
            glyph().foregroundStyle(tint.gradient)
        }
    }

    private func specularRim(_ shape: RoundedRectangle) -> some View {
        let rimWidth = size * 0.022
        return ZStack {
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.55), location: 0.0),
                        .init(color: Color.white.opacity(0.16), location: 0.30),
                        .init(color: Color.white.opacity(0.05), location: 0.55),
                        .init(color: Color.white.opacity(0.32), location: 1.0),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: rimWidth
            )
            shape
                .inset(by: rimWidth)
                .strokeBorder(Color.black.opacity(0.55), lineWidth: 0.75)
        }
    }
}

// MARK: - Navigation & Preferences Model (Snapzy 1:1 Architecture)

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

    /// Unlabelled whitespace-separated sidebar groups (exact Snapzy `PreferencesTab.groups`).
    static let groups: [[CovePreferencesTab]] = [
        [.appearance, .behavior, .appGroups],
        [.miniPlayer, .messages, .calendar, .weather],
        [.permissions],
        [.about],
    ]

    static let sidebarOrder: [CovePreferencesTab] = groups.flatMap { $0 }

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
        case .appearance:  return "menubar.dock.rectangle"
        case .behavior:    return "sparkles"
        case .appGroups:   return "square.grid.2x2.fill"
        case .miniPlayer:  return "music.note"
        case .messages:    return "message.fill"
        case .calendar:    return "calendar"
        case .weather:     return "cloud.sun.fill"
        case .permissions: return "lock.shield.fill"
        case .about:       return "info.circle.fill"
        }
    }

    var iconTint: CovePreferencesIconTint {
        switch self {
        case .appearance:  return .blue
        case .behavior:    return CovePreferencesIconTint(hue: 282, saturation: 0.55)
        case .appGroups:   return CovePreferencesIconTint(hue: 196, saturation: 0.62)
        case .miniPlayer:  return CovePreferencesIconTint(hue: 350, saturation: 0.62)
        case .messages:    return CovePreferencesIconTint(hue: 150, saturation: 0.60)
        case .calendar:    return CovePreferencesIconTint(hue: 4, saturation: 0.68)
        case .weather:     return CovePreferencesIconTint(hue: 204, saturation: 0.66)
        case .permissions: return CovePreferencesIconTint(hue: 18, saturation: 0.64)
        case .about:       return .blue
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
        .init(tab: .appearance, section: "Dock Style", title: "Dock Style", keywords: ["glass", "snow", "winter", "christmas", "tide", "ocean", "water", "bloom", "flower", "garden", "dusk", "city", "pixel", "retro", "cat", "night", "theme", "scene", "animated", "background"]),
        .init(tab: .appearance, section: "Position & Size", title: "Position on Screen", keywords: ["left", "bottom", "right", "edge", "orientation"]),
        .init(tab: .appearance, section: "Position & Size", title: "Display", keywords: ["monitor", "screen", "roaming", "multi-monitor", "primary", "pinned"]),
        .init(tab: .appearance, section: "Position & Size", title: "Icon Size", keywords: ["tile", "scale", "pixels", "pt"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnification", keywords: ["fisheye", "hover", "zoom", "wave"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnified Size", keywords: ["large", "zoom", "max"]),
        .init(tab: .appearance, section: "Position & Size", title: "Automatically Hide and Show Dock", keywords: ["autohide", "auto hide", "hide", "show", "edge"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show Indicators for Open Apps", keywords: ["dot", "running", "active"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show Suggested and Recent Apps", keywords: ["recents", "history"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Dim Hidden Application Icons", keywords: ["hidden", "opacity", "blur", "dim"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Festive Finder Icon", keywords: ["christmas", "santa", "hat", "scarf", "finder", "holiday", "noel"]),
        .init(tab: .appearance, section: "Dock Profiles", title: "Active Profile", keywords: ["profile", "work", "focus", "presentation", "layout", "preset", "cove://"]),

        .init(tab: .appGroups, section: "Opening Style", title: "Default Group Style", keywords: ["group", "folder", "glass", "grid", "radial", "arc", "fan", "ios", "pages"]),
        .init(tab: .appGroups, section: "Dock Groups", title: "Dock Groups", keywords: ["group", "bundle", "folder", "apps", "add", "delete", "rename", "ungroup"]),

        .init(tab: .behavior, section: "App Launcher (ZApps)", title: "Use ZApps Instead of macOS Apps", keywords: ["zapps", "apps", "launchpad", "launcher", "zig", "spotlight", "option space", "finder"]),
        .init(tab: .behavior, section: "App Launcher (ZApps)", title: "4–5 Finger Trackpad Pinch", keywords: ["zapps", "trackpad", "pinch", "spread", "gesture", "multitouch"]),

        .init(tab: .behavior, section: "Dock Tools", title: "Dock-Anchored System HUD", keywords: ["volume", "brightness", "backlight", "osd", "bezel", "hud", "notch", "speaker", "sun", "input", "telex", "caps lock", "bluetooth", "airpods", "battery", "magsafe", "microphone", "mic", "mute", "downloads", "finder", "drop shelf"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Input Source & Caps Lock", keywords: ["keyboard", "language", "vietnamese", "telex", "abc", "input", "caps lock"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Bluetooth & Battery Events", keywords: ["bluetooth", "airpods", "headphones", "battery", "charging", "magsafe", "power"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Live Microphone Privacy", keywords: ["microphone", "mic", "mute", "unmute", "privacy", "call", "zoom", "meet"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Downloads & Finder Progress", keywords: ["downloads", "safari", "finder", "copy", "progress", "drop shelf", "activity"]),
        .init(tab: .behavior, section: "Dock Tools", title: "External Display DDC/CI", keywords: ["ddc", "ci", "hdmi", "displayport", "usb-c", "external", "monitor", "brightness", "volume"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Privacy Shield", keywords: ["privacy", "shield", "screen share", "stream", "redact", "messages", "calendar", "zoom"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Hover Window Previews", keywords: ["expose", "thumbnails", "windows", "preview", "close", "hover"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Drop Shelf on File Drag", keywords: ["yoink", "dropover", "shelf", "drag", "drop", "files", "hold"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Open Folder Stacks on Hover", keywords: ["downloads", "stack", "fan", "grid", "quicklook", "hover"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize Effect", keywords: ["genie", "scale", "suck", "metal", "animation"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize Windows into App Icon", keywords: ["fold", "collapse"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Completely Suppress macOS Dock", keywords: ["suppress", "block", "hide", "stock", "apple", "dock.app", "background", "opt+cmd+d"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Automatically Hide and Show Cove", keywords: ["autohide", "edge"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-Hide in Fullscreen", keywords: ["fullscreen", "video", "game", "hide"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Launch Cove at Login", keywords: ["launchd", "login", "startup", "boot", "launch agent"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-Hide Delay", keywords: ["delay", "seconds"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Animate Opening Applications", keywords: ["bounce", "launch", "jump"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Glass Ripple", keywords: ["reflection", "light", "hover", "badge", "indicator", "animations"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Press Scale Feedback", keywords: ["click", "press", "spring"]),

        .init(tab: .miniPlayer, section: "Inline Now Playing", title: "Show Mini Player in Dock", keywords: ["music", "spotify", "sodamusic", "media", "audio", "heart", "like"]),
        .init(tab: .miniPlayer, section: "Inline Now Playing", title: "Now Playing", keywords: ["track", "artist", "artwork", "paused"]),

        .init(tab: .messages, section: "Unread Contact Avatars", title: "Show Unread Messages Pill", keywords: ["imessage", "sms", "avatars", "pill"]),
        .init(tab: .messages, section: "Unread Contact Avatars", title: "Maximum Avatars", keywords: ["count", "limit", "contacts"]),
        .init(tab: .messages, section: "Unread Contact Avatars", title: "Preview Unread Pill on Dock", keywords: ["sample", "test", "preview"]),

        .init(tab: .calendar, section: "Calendar Integration", title: "Enable Calendar Widget", keywords: ["calendar", "schedule", "events", "quick peek", "dock"]),
        .init(tab: .calendar, section: "Calendar Integration", title: "Display Style", keywords: ["popover", "hover", "inline", "dock", "pill", "capsule"]),
        .init(tab: .calendar, section: "Display Details", title: "Show Event Countdown", keywords: ["countdown", "next", "upcoming", "timer"]),
        .init(tab: .calendar, section: "Display Details", title: "Show Lunar Date", keywords: ["lunar", "am lich", "chinese", "vietnamese"]),
        .init(tab: .calendar, section: "Display Details", title: "Preview Sample Events on Dock", keywords: ["sample", "preview", "test", "calendar"]),

        .init(tab: .weather, section: "Weather Integration", title: "Enable Weather Widget", keywords: ["weather", "forecast", "temperature", "rain", "uv", "dock"]),
        .init(tab: .weather, section: "Weather Integration", title: "Display Style", keywords: ["weather", "popover", "hover", "inline", "dock", "pill", "capsule"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Temperature Unit", keywords: ["celsius", "fahrenheit", "unit", "auto", "degrees"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Location", keywords: ["city", "automatic", "custom", "gps", "search"]),
        .init(tab: .weather, section: "Forecast & Location", title: "Preview Sample Weather on Dock", keywords: ["sample", "preview", "weather", "test"]),

        .init(tab: .permissions, section: "Permissions", title: "Accessibility", keywords: ["event tap", "genie", "tcc", "like"]),
        .init(tab: .permissions, section: "Permissions", title: "Screen Recording", keywords: ["capture", "window", "snapshot", "genie"]),
        .init(tab: .permissions, section: "Permissions", title: "Full Disk Access", keywords: ["messages", "chat.db", "sqlite", "full disk"]),
        .init(tab: .permissions, section: "Permissions", title: "Calendar", keywords: ["calendar", "eventkit", "events", "schedule"]),
        .init(tab: .permissions, section: "Permissions", title: "Location Services", keywords: ["weather", "location", "gps", "city", "corelocation"]),
        .init(tab: .permissions, section: "Permissions", title: "Contacts", keywords: ["photos", "avatars", "names"]),

        .init(tab: .about, section: "About", title: "Guided Setup", keywords: ["onboarding", "welcome", "tour"]),
        .init(tab: .about, section: "About", title: "macOS Dock Layout", keywords: ["import", "sync", "plist"]),
    ]

    static func groupedSearch(_ rawQuery: String) -> [CovePreferencesSearchGroup] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var groups: [CovePreferencesSearchGroup] = []
        for tab in CovePreferencesTab.sidebarOrder {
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
    @Published var nowPlayingSummary: String = "Idle — play audio in any app to reveal the Mini Player"
    @Published var nowPlayingStateLabel: String = "Idle"
    @Published var nowPlayingIsActive: Bool = false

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
            weatherLiveSummary = "Grant Location Services below or pick a Custom City (zero IP tracking)"
        } else {
            let backend = DKWeatherMonitor.isAppleWeatherKitEntitled() ? "Apple WeatherKit" : "CoreLocation + coarse city grid"
            weatherLiveSummary = "Private local forecast (\(backend))"
        }

        if let snap = controller?.nowPlayingMonitor.currentSnapshot, snap.hasVisibleMetadata {
            let right = !snap.artist.isEmpty ? snap.artist : (snap.preferredBundleIdentifier ?? "Now Playing")
            nowPlayingSummary = "\(snap.displayTitle) — \(right)"
            nowPlayingStateLabel = snap.playing ? "Playing" : "Paused"
            nowPlayingIsActive = true
        } else {
            nowPlayingSummary = "Idle — play audio in any app to reveal the Mini Player"
            nowPlayingStateLabel = "Idle"
            nowPlayingIsActive = false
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
        if st == .denied || st == .restricted {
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

// MARK: - Snapzy 1:1 SettingRow (Compact Single-Line Row + Hover ⓘ Hint)

private enum CoveSettingRowDescriptionStyle {
    case hint
    case subtitle
}

private struct CoveInfoHintBadge: View {
    let text: String
    @State private var isPresented = false
    @State private var isHovered = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary.opacity(0.75))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(text)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 250, alignment: .leading)
                .padding(10)
        }
    }
}

private struct CoveSettingRow<Content: View>: View {
    let title: String
    var description: String? = nil
    var descriptionStyle: CoveSettingRowDescriptionStyle = .hint
    var alignment: VerticalAlignment = .center
    @ViewBuilder let content: () -> Content

    @Environment(\.coveHighlightedSetting) private var highlightedSetting

    var body: some View {
        HStack(alignment: alignment, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                    if descriptionStyle == .hint, let description, !description.isEmpty {
                        CoveInfoHintBadge(text: description)
                    }
                }
                if descriptionStyle == .subtitle, let description, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 12)
            content()
        }
        .id(title)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(highlightedSetting == title ? 0.16 : 0))
                .padding(.horizontal, -6)
                .padding(.vertical, -4)
                .animation(.easeInOut(duration: 0.35), value: highlightedSetting == title)
        }
    }
}

// MARK: - Snapzy 1:1 Visual Option Tile & Large Era-Adaptive Mac Screen Mockups

private struct CoveVisualOptionTile<Thumbnail: View>: View {
    let title: String
    let isSelected: Bool
    var size: CGSize = CGSize(width: 176, height: 112)
    let action: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private static var ringInset: CGFloat { 3.5 }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                thumbnail()
                    .frame(width: size.width, height: size.height)
                    .clipShape(CoveRadius.rect(10))
                    .overlay {
                        CoveRadius.rect(10)
                            .strokeBorder(hairlineColor, lineWidth: 0.75)
                    }
                    .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                    .brightness(isHovering && !isSelected ? 0.04 : 0)
                    .padding(Self.ringInset)
                    .overlay {
                        CoveRadius.rect(10 + Self.ringInset)
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            .opacity(isSelected ? 1 : 0)
                    }

                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var hairlineColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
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
    case glass = 0, snow = 1, bloom = 2, dusk = 3, tide = 4

    static let gallery: [CoveDockStyle] = [.glass, .bloom, .tide, .snow, .dusk]

    var title: String {
        switch self {
        case .glass: return "Glass"
        case .snow: return "Snow"
        case .tide: return "Tide"
        case .bloom: return "Bloom"
        case .dusk: return "Night City"
        }
    }

    var detail: String {
        switch self {
        case .glass: return "Apple’s Liquid Glass, matched to your Mac’s appearance."
        case .snow: return "Fresh snow settles on the Dock. Pines and a snowman stand in the drift, icicles hang from the edge, and flakes keep falling."
        case .tide: return "Your apps float in shallow water. Caustic light ripples across the floor, the surface rolls, and bubbles rise."
        case .bloom: return "A paper card with a living meadow along its top edge. Stems sway, flowers open, and petals drift past."
        case .dusk: return "A pixel-art city lives on top of your Dock. Windows switch on and off, neon signs buzz, rooftop beacons blink, and a ginger cat strolls past."
        }
    }
}

private struct CoveDockStylePreview: View {
    let style: CoveDockStyle

    private static let tile = CGSize(width: 100, height: 68)
    private static let dock = CGSize(width: 86, height: 24)
    private let running: Set<CoveMockupRealApp> = [.finder, .music]

    private func texture(_ opacity: Double) -> some View {
        Group {
            if let img = DKGlassFloorView.grainTexture(for: DKDockFinish(rawValue: style.rawValue)) {
                Image(nsImage: img).resizable(resizingMode: .tile).opacity(opacity)
            }
        }
    }

    private var accent: Color {
        Color(nsColor: DKDockThemeScene.accentColor(for: DKDockFinish(rawValue: style.rawValue)))
    }

    @ViewBuilder private var slab: some View {
        let h = Self.dock.height
        let capsule = RoundedRectangle(cornerRadius: h * 0.42, style: .continuous)
        switch style {
        case .glass:
            CoveMiniEraSurface(cornerRadius: h * 0.42, isDockFloor: true, darkStrength: 0.32)
        case .snow:
            capsule
                .fill(LinearGradient(colors: [Color(red: 0.235, green: 0.315, blue: 0.465),
                                              Color(red: 0.065, green: 0.085, blue: 0.165)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(texture(0.8).clipShape(capsule))
                .overlay(capsule.strokeBorder(LinearGradient(colors: [Color(red: 0.92, green: 0.97, blue: 1).opacity(0.5), .clear, .black.opacity(0.5)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.38), radius: 3, y: 2)
                .overlay(alignment: .top) {
                    Canvas { ctx, size in
                        let base = size.height
                        let inset: CGFloat = 6
                        var cap = Path()
                        cap.move(to: CGPoint(x: inset, y: base + 0.6))
                        var x = inset
                        while x <= size.width - inset {
                            let e = min(1, min(x - inset, size.width - inset - x) / 6)
                            let d = e * (1.4 + 0.6 * sin(x * 0.5 + 1.3))
                            cap.addLine(to: CGPoint(x: x, y: base - d))
                            x += 1
                        }
                        cap.addLine(to: CGPoint(x: size.width - inset, y: base + 0.6))
                        cap.closeSubpath()
                        ctx.fill(cap, with: .color(Color(red: 0.965, green: 0.98, blue: 1)))
                        for (tx, th) in [(0.12, 7.0), (0.19, 5.0), (0.62, 6.5), (0.84, 5.5)] {
                            let cx = size.width * tx
                            var tree = Path()
                            tree.move(to: CGPoint(x: cx, y: base - 1 - th))
                            tree.addLine(to: CGPoint(x: cx + th * 0.36, y: base - 1))
                            tree.addLine(to: CGPoint(x: cx - th * 0.36, y: base - 1))
                            tree.closeSubpath()
                            ctx.fill(tree, with: .color(Color(red: 0.15, green: 0.31, blue: 0.28)))
                            var snowTip = Path()
                            snowTip.move(to: CGPoint(x: cx, y: base - 1 - th))
                            snowTip.addLine(to: CGPoint(x: cx + th * 0.16, y: base - 1 - th * 0.55))
                            snowTip.addLine(to: CGPoint(x: cx - th * 0.16, y: base - 1 - th * 0.55))
                            snowTip.closeSubpath()
                            ctx.fill(snowTip, with: .color(.white))
                        }
                        let sx = size.width * 0.36
                        ctx.fill(Path(ellipseIn: CGRect(x: sx - 1.8, y: base - 4.6, width: 3.6, height: 3.6)), with: .color(.white))
                        ctx.fill(Path(ellipseIn: CGRect(x: sx - 1.2, y: base - 6.8, width: 2.4, height: 2.4)), with: .color(.white))
                        for (fx, fy) in [(0.08, 0.15), (0.27, 0.45), (0.45, 0.1), (0.55, 0.55), (0.72, 0.25), (0.93, 0.5), (0.36, 0.2)] {
                            ctx.fill(Path(ellipseIn: CGRect(x: size.width * fx, y: size.height * fy * 0.6, width: 1.3, height: 1.3)),
                                     with: .color(.white.opacity(0.9)))
                        }
                    }
                    .frame(height: 22)
                    .offset(y: -22)
                }
        case .tide:
            capsule
                .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.30, blue: 0.36),
                                              Color(red: 0.01, green: 0.055, blue: 0.09)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(texture(0.28).clipShape(capsule))
                .overlay {
                    Canvas { ctx, size in
                        var wave = Path()
                        for i in stride(from: 0, through: size.width, by: 1) {
                            let y = 2.2 + 0.9 * sin(i / 5)
                            if i == 0 { wave.move(to: CGPoint(x: i, y: y)) } else { wave.addLine(to: CGPoint(x: i, y: y)) }
                        }
                        ctx.stroke(wave, with: .color(.white.opacity(0.75)), lineWidth: 0.6)
                        for (bx, by, r) in [(0.2, 0.7, 1.4), (0.55, 0.55, 1.0), (0.82, 0.75, 1.6)] {
                            ctx.stroke(Path(ellipseIn: CGRect(x: size.width * bx, y: size.height * by, width: r * 2, height: r * 2)),
                                       with: .color(.white.opacity(0.7)), lineWidth: 0.4)
                        }
                    }
                    .clipShape(capsule)
                }
                .overlay(capsule.strokeBorder(LinearGradient(colors: [Color(red: 0.85, green: 1, blue: 1).opacity(0.5), .clear, .black.opacity(0.5)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.38), radius: 3, y: 2)
        case .bloom:
            let card = RoundedRectangle(cornerRadius: h * 0.24, style: .continuous)
            card
                .fill(LinearGradient(colors: [Color(red: 0.972, green: 0.958, blue: 0.926),
                                              Color(red: 0.918, green: 0.895, blue: 0.848)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(texture(1).clipShape(card))
                .overlay(card.strokeBorder(LinearGradient(colors: [.white.opacity(0.9), Color(red: 0.45, green: 0.37, blue: 0.27).opacity(0.34)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 3, y: 2.5)
                .overlay(alignment: .top) {
                    Canvas { ctx, size in
                        let colors: [Color] = [Color(red: 0.82, green: 0.46, blue: 0.38), Color(red: 0.88, green: 0.70, blue: 0.36),
                                               Color(red: 0.88, green: 0.60, blue: 0.64), Color(red: 0.64, green: 0.57, blue: 0.80)]
                        var i = 0
                        var x: CGFloat = 3
                        while x < size.width - 2 {
                            let hgt = 3 + CGFloat((i * 37) % 6)
                            let lean = CGFloat((i * 13) % 5) - 2
                            var stem = Path()
                            stem.move(to: CGPoint(x: x, y: size.height))
                            stem.addQuadCurve(to: CGPoint(x: x + lean * 0.5, y: size.height - hgt), control: CGPoint(x: x, y: size.height - hgt * 0.6))
                            ctx.stroke(stem, with: .color(Color(red: 0.42, green: 0.54, blue: 0.36)), lineWidth: 0.5)
                            if i % 3 == 0 {
                                ctx.fill(Path(ellipseIn: CGRect(x: x + lean * 0.5 - 1.1, y: size.height - hgt - 1.1, width: 2.2, height: 2.2)),
                                         with: .color(colors[i % colors.count]))
                            }
                            i += 1
                            x += 3.4
                        }
                    }
                    .frame(height: 10)
                    .offset(y: -10)
                }
        case .dusk:
            capsule
                .fill(LinearGradient(colors: [Color(red: 0.125, green: 0.105, blue: 0.265),
                                              Color(red: 0.40, green: 0.20, blue: 0.36)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(capsule.strokeBorder(LinearGradient(colors: [Color(red: 0.86, green: 0.74, blue: 1).opacity(0.45), .clear, .black.opacity(0.5)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.36), radius: 3, y: 2)
                .overlay(alignment: .top) {
                    Canvas { ctx, size in
                        let u: CGFloat = 1
                        let base = size.height
                        let far = Color(red: 0.20, green: 0.155, blue: 0.34)
                        let near = Color(red: 0.072, green: 0.056, blue: 0.125)
                        let roof = Color(red: 0.27, green: 0.20, blue: 0.44)
                        let warm = Color(red: 1, green: 0.82, blue: 0.44)
                        func px(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color) {
                            ctx.fill(Path(CGRect(x: x * u, y: base - (y + h) * u, width: w * u, height: h * u)), with: .color(c))
                        }
                        var x: CGFloat = 6
                        var i = 0
                        while x < size.width - 6 {
                            let bw = CGFloat(3 + (i * 7) % 4), bh = CGFloat(9 + (i * 5) % 8)
                            px(x, 0, bw, bh, far)
                            x += bw; i += 1
                        }
                        x = 6; i = 0
                        while x < size.width - 6 {
                            let bw = CGFloat(3 + (i * 5) % 4), bh = CGFloat(4 + (i * 11) % 7)
                            px(x, 0, bw, bh, near)
                            px(x, bh - 1, bw, 1, roof)
                            if i % 3 == 1 { px(x + 1, bh, 1, 3, near); px(x + 1, bh + 3, 1, 1, Color(red: 1, green: 0.28, blue: 0.28)) }
                            var wy: CGFloat = 1
                            while wy < bh - 2 {
                                if (i + Int(wy)) % 3 != 0 { px(x + 1, wy, 1, 1, warm) }
                                wy += 2
                            }
                            if i == 4 { px(x, bh - 4, 3, 1, Color(red: 1, green: 0.36, blue: 0.66)) }
                            x += bw; i += 1
                        }
                        px(size.width * 0.38, 0, 4, 2, Color(red: 0.97, green: 0.63, blue: 0.30))
                        px(size.width * 0.38 + 3, 2, 2, 1, Color(red: 0.97, green: 0.63, blue: 0.30))
                        px(size.width * 0.88, 16, 2, 4, Color(red: 1, green: 0.94, blue: 0.78))
                        px(size.width * 0.88 + 2, 15, 1, 1, Color(red: 1, green: 0.94, blue: 0.78))
                        px(size.width * 0.88 + 2, 20, 1, 1, Color(red: 1, green: 0.94, blue: 0.78))
                        for (fx, fy) in [(0.15, 19.0), (0.3, 21.0), (0.52, 18.0), (0.7, 20.0)] {
                            px((size.width * fx).rounded(), fy, 1, 1, .white.opacity(0.85))
                        }
                    }
                    .frame(height: 22)
                    .offset(y: -22)
                }
        }
    }

    @ViewBuilder private var indicator: some View {
        switch style {
        case .glass:
            Circle().fill(Color.white).frame(width: 2, height: 2)
        case .bloom:
            Capsule().fill(accent.opacity(0.92)).frame(width: 3.2, height: 1.4)
        default:
            Circle().fill(accent).frame(width: 2, height: 2).shadow(color: accent, radius: 1.4)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let wallpaper = CoveMiniDesktopWallpaperCache.shared.thumbnailImage() {
                Image(nsImage: wallpaper).resizable().scaledToFill()
                    .frame(width: Self.tile.width, height: Self.tile.height).clipped()
            } else {
                Color(red: 0.32, green: 0.45, blue: 0.52)
            }
            HStack(spacing: 3) {
                ForEach([CoveMockupRealApp.finder, .safari, .music, .messages], id: \.self) { app in
                    CoveMiniRealIconView(app: app, size: 16)
                        .saturation(style == .glass ? 1 : 0.9)
                        .shadow(color: .black.opacity(0.22), radius: 0.6, y: 0.5)
                        .overlay(alignment: .bottom) {
                            if running.contains(app) { indicator.offset(y: 3) }
                        }
                }
            }
            .frame(width: Self.dock.width, height: Self.dock.height)
            .background { slab }
            .padding(.bottom, 6)
        }
        .frame(width: Self.tile.width, height: Self.tile.height)
        .accessibilityHidden(true)
    }
}

private struct CoveMiniDesktopPositionThumbnail: View {
    /// 0 = bottom, 1 = left, 2 = right
    let orientation: Int

    var body: some View {
        CoveMiniMacScreenFrame {
            if orientation == 1 || orientation == 2 {
                HStack {
                    if orientation == 2 { Spacer(minLength: 0) }
                    VStack(spacing: 2.5) {
                        CoveMiniRealIconView(app: .finder, size: 9.5)
                        CoveMiniRealIconView(app: .safari, size: 9.5)
                        CoveMiniRealIconView(app: .messages, size: 9.5)
                        CoveMiniRealIconView(app: .calendar, size: 9.5)
                        CoveMiniRealIconView(app: .notes, size: 9.5)
                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 7.5, height: 0.6)
                            .padding(.vertical, 0.5)
                        CoveMiniRealIconView(app: .trash, size: 9.5)
                    }
                    .padding(.vertical, 4.0)
                    .padding(.horizontal, 3.0)
                    .background(CoveMiniEraSurface(cornerRadius: 5.0, isDockFloor: true, darkStrength: 0.50))
                    .shadow(color: .black.opacity(0.38), radius: 3.5, y: 1.5)
                    .padding(orientation == 1 ? .leading : .trailing, 3.8)
                    .padding(.top, 9)
                    if orientation == 1 { Spacer(minLength: 0) }
                }
            } else {
                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .top, spacing: 3.2) {
                        CoveMiniRealIconView(app: .finder, size: 11.8, isRunning: true)
                        CoveMiniRealIconView(app: .safari, size: 11.8, isRunning: true)
                        CoveMiniRealIconView(app: .messages, size: 11.8)
                        CoveMiniRealIconView(app: .calendar, size: 11.8)
                        CoveMiniRealIconView(app: .notes, size: 11.8)
                        CoveMiniRealIconView(app: .settings, size: 11.8)
                        Rectangle()
                            .fill(Color.white.opacity(0.30))
                            .frame(width: 0.6, height: 9.5)
                            .padding(.top, 1.0)
                        CoveMiniRealIconView(app: .trash, size: 11.8)
                    }
                    .padding(.horizontal, 5.2)
                    .padding(.top, 3.5)
                    .padding(.bottom, 2.4)
                    .background(CoveMiniEraSurface(cornerRadius: 6.2, isDockFloor: true, darkStrength: 0.50))
                    .shadow(color: .black.opacity(0.40), radius: 4, y: 1.5)
                    .padding(.bottom, 4.0)
                }
            }
        }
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
            .animation(.easeOut(duration: 0.12), value: isHovering)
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
                    withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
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

// MARK: - Snapzy 1:1 Sidebar Profile Header & Rows

private struct CoveSidebarIcon: View {
    let tab: CovePreferencesTab
    var size: CGFloat = 22
    var duotone: Bool = true

    var body: some View {
        if tab == .about {
            CovePreferencesIconTile(size: size, tint: tab.iconTint, duotone: false) {
                CoveBrandMarkView()
                    .frame(width: size * 0.72, height: size * 0.72)
            }
        } else {
            CovePreferencesIconTile(size: size, tint: tab.iconTint, duotone: duotone) {
                Image(systemName: tab.symbol)
                    .symbolRenderingMode(duotone ? .palette : .monochrome)
                    .font(.system(size: size * 0.50, weight: .bold, design: .rounded))
            }
        }
    }
}

private struct CoveSidebarProfileHeader: View {
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "v\(v)"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .shadow(color: Color.black.opacity(0.15), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Cove")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)

                        Text(verbatim: "\(appVersion) · Stable")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 54)
            .background {
                CoveRadius.rect(CoveRadius.card)
                    .fill(Color.primary.opacity(isSelected ? 0.08 : (isHovering ? 0.045 : 0)))
            }
            .contentShape(CoveRadius.rect(CoveRadius.card))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("About Cove")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CoveSidebarRow: View {
    let tab: CovePreferencesTab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false
    private static let height: CGFloat = 32

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                CoveSidebarIcon(tab: tab, size: 22, duotone: true)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: Self.height)
            .background {
                CoveRadius.controlRect(forHeight: Self.height)
                    .fill(Color.primary.opacity(isSelected ? 0.08 : (isHovering ? 0.045 : 0)))
            }
            .contentShape(CoveRadius.controlRect(forHeight: Self.height))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CoveSidebarSearchResultRow: View {
    let entry: CovePreferencesSearchEntry
    let query: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false
    private static let leadingInset: CGFloat = 7 + 22 + 9

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(highlightedTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                if let section = entry.section, !section.isEmpty {
                    Text(section)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Self.leadingInset)
            .padding(.trailing, 7)
            .padding(.vertical, 5)
            .background {
                CoveRadius.controlRect(forHeight: 32)
                    .fill(Color.primary.opacity(isSelected ? 0.08 : (isHovering ? 0.045 : 0)))
            }
            .contentShape(CoveRadius.controlRect(forHeight: 32))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    private var highlightedTitle: AttributedString {
        var attr = AttributedString(entry.title)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty, let r = attr.range(of: q, options: .caseInsensitive) {
            attr[r].font = .system(size: 12, weight: .semibold)
        }
        return attr
    }
}

private struct CovePreferencesSidebar: View {
    @ObservedObject var store: CoveSettingsStore
    @State private var searchGroups: [CovePreferencesSearchGroup] = []
    @State private var activeResultID: String?
    @FocusState private var isSearchFocused: Bool

    private var isSearching: Bool {
        !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var flatResults: [CovePreferencesSearchEntry] {
        searchGroups.flatMap { group in
            [CovePreferencesSearchEntry(page: group.tab)] + group.settings
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if isSearching {
                        searchResultList
                    } else {
                        browseContent
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .focusable()
            .modifier(CoveFocusEffectDisabledModifier())
            .onMoveCommand(perform: moveSelection)
        }
        .background {
            Button("") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
        .onChange(of: store.searchQuery) { _, newValue in
            searchGroups = CoveSearchCatalog.groupedSearch(newValue)
            activeResultID = nil
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearchFocused)
                .onSubmit {
                    let results = flatResults
                    if let entry = results.first(where: { $0.id == activeResultID }) ?? results.first {
                        open(entry)
                    }
                }
                .onMoveCommand(perform: moveSelection)
                .onExitCommand { store.searchQuery = "" }

            if isSearching {
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(isSearchFocused ? 0.12 : 0.04), lineWidth: 1))
    }

    @ViewBuilder
    private var searchResultList: some View {
        if searchGroups.isEmpty {
            Text("No matching settings")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        } else {
            VStack(spacing: 10) {
                ForEach(searchGroups) { group in
                    VStack(spacing: 2) {
                        CoveSidebarRow(
                            tab: group.tab,
                            isSelected: isPageRowSelected(group.tab)
                        ) {
                            open(CovePreferencesSearchEntry(page: group.tab))
                        }

                        ForEach(group.settings) { entry in
                            CoveSidebarSearchResultRow(
                                entry: entry,
                                query: store.searchQuery,
                                isSelected: activeResultID == entry.id
                            ) {
                                open(entry)
                            }
                        }
                    }
                }
            }
        }
    }

    private var browseContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            CoveSidebarProfileHeader(isSelected: store.selectedTab == .about) {
                store.select(.about)
            }

            ForEach(Array(CovePreferencesTab.groups.enumerated()), id: \.offset) { _, group in
                VStack(spacing: 2) {
                    ForEach(group) { tab in
                        CoveSidebarRow(tab: tab, isSelected: store.selectedTab == tab) {
                            store.select(tab)
                        }
                    }
                }
            }
        }
    }

    private func isPageRowSelected(_ tab: CovePreferencesTab) -> Bool {
        guard store.selectedTab == tab else { return false }
        return activeResultID == nil || activeResultID == tab.rawValue
    }

    private func open(_ entry: CovePreferencesSearchEntry) {
        activeResultID = entry.id
        store.reveal(entry)
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let step: Int
        switch direction {
        case .up:   step = -1
        case .down: step = 1
        default:    return
        }

        if isSearching {
            let order = flatResults
            guard !order.isEmpty else { return }
            let cur = order.firstIndex { $0.id == activeResultID }
            let next = cur.map { min(max($0 + step, 0), order.count - 1) } ?? (step > 0 ? 0 : order.count - 1)
            open(order[next])
            return
        }

        let order = CovePreferencesTab.sidebarOrder
        let cur = order.firstIndex(of: store.selectedTab)
        let next = cur.map { min(max($0 + step, 0), order.count - 1) } ?? 0
        store.select(order[next])
    }
}

private struct CoveFocusEffectDisabledModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

// MARK: - Snapzy 1:1 About Page (Hand Mirror Card Aesthetic, No Redundant Hero Card)

private struct CoveAboutSettingsView: View {
    @ObservedObject var store: CoveSettingsStore

    @State private var autoCheckUpdates: Bool = DKSparkleUpdater.shared().automaticallyChecksForUpdates
    @State private var autoDownloadUpdates: Bool = DKSparkleUpdater.shared().automaticallyDownloadsUpdates

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Cove \(version) (\(build))"
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    heroSection
                    updatesCard
                    attributionCard
                    actionsAndLinksCard
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 28)
            }
        }
        .onAppear {
            autoCheckUpdates = DKSparkleUpdater.shared().automaticallyChecksForUpdates
            autoDownloadUpdates = DKSparkleUpdater.shared().automaticallyDownloadsUpdates
        }
    }

    private var updatesCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Software Updates")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.primary)
                    Text("Signed with Sparkle 2 EdDSA")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Button("Check for Updates…") {
                    DKSparkleUpdater.shared().checkForUpdates()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .id("Software Updates")
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            cardDivider

            HStack(alignment: .center) {
                Text("Automatically Check for Updates")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Toggle("", isOn: $autoCheckUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: autoCheckUpdates) { _, newValue in
                        DKSparkleUpdater.shared().automaticallyChecksForUpdates = newValue
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            cardDivider

            HStack(alignment: .center) {
                Text("Automatically Download Updates")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Toggle("", isOn: $autoDownloadUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: autoDownloadUpdates) { _, newValue in
                        DKSparkleUpdater.shared().automaticallyDownloadsUpdates = newValue
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .coveCardContainer(maxWidth: 480)
    }

    private var heroSection: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
                .shadow(color: Color.black.opacity(0.06), radius: 3, x: 0, y: 1)

            VStack(spacing: 3) {
                Text(verbatim: "Cove")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.primary)

                Text("Native macOS Liquid Glass Dock engineered in C, Objective-C, and Metal.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 420)
            }

            Text(appVersion)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Color.secondary)
                .padding(.top, 6)
        }
        .padding(.bottom, 4)
    }

    private var attributionCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text("Made by")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Link(destination: URL(string: "https://github.com/williamcachamwri")!) {
                    Text("williamcachamwri")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            cardDivider

            HStack(alignment: .center) {
                Text("Architecture")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Text("C · Objective-C · Zig · Metal · SwiftUI")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .coveCardContainer(maxWidth: 480)
    }

    private var actionsAndLinksCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text("Guided Setup")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Open Onboarding") {
                    store.controller?.onRequestOpenOnboarding?()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .id("Guided Setup")
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            cardDivider

            HStack(alignment: .center) {
                Text("macOS Dock Layout")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Import Layout") {
                    if let ctrl = store.controller {
                        _ = ctrl.actions.execute(DKMenuCommandImportFromDock, for: nil)
                        store.syncFromController()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .id("macOS Dock Layout")
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            cardDivider

            HStack(alignment: .top) {
                Text("Support")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)

                Spacer(minLength: 20)

                VStack(alignment: .trailing, spacing: 8) {
                    supportLink(title: "GitHub Repository", url: "https://github.com/williamcachamwri/Cove")
                    supportLink(title: "Report an Issue", url: "https://github.com/williamcachamwri/Cove/issues")
                    Button {
                        store.openSystemSettings("x-apple.systempreferences:com.apple.Desktop-Settings.extension")
                    } label: {
                        HStack(spacing: 4) {
                            Text("Desktop & Dock Settings")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor.opacity(0.8))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .coveCardContainer(maxWidth: 480)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .padding(.horizontal, 12)
    }

    private func supportLink(title: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor.opacity(0.8))
            }
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    func coveCardContainer(maxWidth: CGFloat) -> some View {
        background {
            CoveRadius.rect(CoveRadius.card)
                .fill(Color.primary.opacity(0.04))
        }
        .clipShape(CoveRadius.rect(CoveRadius.card))
        .frame(maxWidth: maxWidth)
    }
}

// MARK: - Snapzy 1:1 Root Preferences View

struct CovePreferencesView: View {
    @ObservedObject var store: CoveSettingsStore

    private static let fixedSidebarWidth: CGFloat = 220

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { .all }, set: { _ in })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            CovePreferencesSidebar(store: store)
                .modifier(CoveSidebarToggleRemovalModifier())
                .navigationSplitViewColumnWidth(
                    min: Self.fixedSidebarWidth,
                    ideal: Self.fixedSidebarWidth,
                    max: Self.fixedSidebarWidth
                )
        } detail: {
            ScrollViewReader { proxy in
                detailPage
                    .environment(\.coveHighlightedSetting, store.highlightedSetting)
                    .onChange(of: store.revealRequest) { _, request in
                        guard let request else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            if request.scrolls {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    proxy.scrollTo(request.title, anchor: .center)
                                }
                            }
                            store.didReveal(request)
                        }
                    }
            }
            .navigationTitle(store.selectedTab.title)
            .navigationSplitViewColumnWidth(min: 480, ideal: 580)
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
        .frame(minWidth: 700, minHeight: 520)
        .background(CoveNonCollapsibleSplitViewBridge())
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshLiveStatus()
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

    // MARK: - Appearance Tab (Exact Snapzy GeneralSettingsView + VisualOptionTile)

    private var appearancePage: some View {
        Form {
            Section("Dock Style") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(CoveDockStyle.gallery, id: \.rawValue) { style in
                            CoveVisualOptionTile(
                                title: style.title,
                                isSelected: store.dockFinish == style,
                                size: CGSize(width: 100, height: 68)
                            ) {
                                guard store.dockFinish != style else { return }
                                store.dockFinish = style
                                store.applyAndSave()
                            } thumbnail: {
                                CoveDockStylePreview(style: style)
                            }
                            .help(style.detail)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    Text(store.dockFinish.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .id("Dock Style")
            }

            Section("Position & Size") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Position on Screen")
                            .font(.system(size: 13))
                        Text("Anchor Cove along the left, bottom, or right screen edge.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        CoveVisualOptionTile(
                            title: "Left",
                            isSelected: store.orientation == 1,
                            size: CGSize(width: 150, height: 96)
                        ) {
                            store.orientation = 1
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 1)
                        }

                        CoveVisualOptionTile(
                            title: "Bottom",
                            isSelected: store.orientation == 0,
                            size: CGSize(width: 150, height: 96)
                        ) {
                            store.orientation = 0
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 0)
                        }

                        CoveVisualOptionTile(
                            title: "Right",
                            isSelected: store.orientation == 2,
                            size: CGSize(width: 150, height: 96)
                        ) {
                            store.orientation = 2
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.vertical, 4)
                .id("Position on Screen")

                CoveSettingRow(
                    title: "Display",
                    description: "Roam Cove across displays by pushing the pointer to any bottom edge, or pin Cove to one display."
                ) {
                    Picker("", selection: $store.displayPlacementSelection) {
                        Text("Automatic Bottom-Edge Roaming").tag("roam")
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
                    .frame(width: 230)
                    .onChange(of: store.displayPlacementSelection) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Icon Size",
                    description: store.hasActiveInlinePills
                        ? "Minimum 40 pt while inline Dock widgets are active. Hold ⌥ while dragging the Dock separator to snap in 16 pt steps."
                        : "Hold ⌥ while dragging the Dock separator to snap in 16 pt increments like macOS Dock."
                ) {
                    let minSz = store.minimumInteractiveTileSize
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { max(minSz, min(128.0, store.tileSize)) },
                                set: {
                                    store.tileSize = $0
                                    store.applyAndSave()
                                }
                            ),
                            in: minSz...128,
                            step: 1
                        )
                        .frame(width: 170)
                        Text("\(Int(max(minSz, min(128.0, store.tileSize)).rounded())) pt")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                CoveSettingRow(
                    title: "Magnification",
                    description: "Smooth sine-integrated fisheye wave on hover while keeping inline pills rigid."
                ) {
                    Toggle("", isOn: $store.magnification)
                        .labelsHidden()
                        .onChange(of: store.magnification) { _, _ in store.applyAndSave() }
                }

                if store.magnification {
                    CoveSettingRow(title: "Magnified Size") {
                        HStack(spacing: 10) {
                            Slider(value: $store.largeSize, in: 44...128, step: 1)
                                .frame(width: 170)
                                .onChange(of: store.largeSize) { _, _ in store.applyAndSave() }
                            Text("\(Int(store.largeSize.rounded())) pt")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }

                CoveSettingRow(
                    title: "Automatically Hide and Show Dock",
                    description: "Slide Cove off-screen when unused and reveal smoothly at the screen edge (⌥⌘D)."
                ) {
                    Toggle("", isOn: $store.autohide)
                        .labelsHidden()
                        .onChange(of: store.autohide) { _, _ in store.applyAndSave() }
                }
            }

            Section("Indicators & Apps") {
                CoveSettingRow(title: "Show Indicators for Open Apps") {
                    Toggle("", isOn: $store.showIndicators)
                        .labelsHidden()
                        .onChange(of: store.showIndicators) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Show Suggested and Recent Apps",
                    description: "Display recently closed unpinned apps beside the divider. Turn off to hide the Recents section."
                ) {
                    Toggle("", isOn: $store.showRecents)
                        .labelsHidden()
                        .onChange(of: store.showRecents) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Dim Hidden Application Icons",
                    description: "Keep disabled so minimized and hidden apps remain crisp at full opacity."
                ) {
                    Toggle("", isOn: $store.showHidden)
                        .labelsHidden()
                        .onChange(of: store.showHidden) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Festive Finder Icon",
                    description: "Dress Finder on Cove with a Liquid Glass Santa hat and winter scarf without modifying Finder.app."
                ) {
                    Toggle("", isOn: $store.festiveFinderIcon)
                        .labelsHidden()
                        .onChange(of: store.festiveFinderIcon) { _, _ in store.applyAndSave() }
                }
            }

            Section("Dock Profiles") {
                CoveSettingRow(
                    title: "Active Profile",
                    description: "Switch pinned apps and widget presets instantly or via cove://profile/set?name=Work."
                ) {
                    HStack(spacing: 8) {
                        Picker("", selection: Binding(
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
                            .help("Delete current profile")
                        }
                    }
                }

                CoveSettingRow(
                    title: "Save Current Layout",
                    description: "Save your current pinned apps and widget settings into a named profile."
                ) {
                    HStack(spacing: 6) {
                        TextField("Profile name…", text: $store.newProfileDraftName)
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
        .formStyle(.grouped)
        .onAppear {
            store.refreshConnectedDisplays()
        }
    }

    // MARK: - App Groups Tab (iOS 9/Page Groups + Glass Grid / Radial Arc Styles)

    private var appGroupsPage: some View {
        Form {
            Section("Opening Style") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Group Style")
                            .font(.system(size: 13))
                        Text("Choose how Dock app groups expand when clicked. You can also override the opening style per group.")
                            .font(.system(size: 11.5))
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
                .id("Default Group Style")

                Text("Drag any Dock app onto the center of another app to bundle them automatically. Each group page holds up to 9 apps with swipe and dot paging.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(store.appGroups.isEmpty ? "No groups configured" : "\(store.appGroups.count) \(store.appGroups.count == 1 ? "group" : "groups") on Dock")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        store.createNewAppGroup()
                    } label: {
                        Label("New Group", systemImage: "plus")
                    }
                    .controlSize(.small)
                }
                .id("Dock Groups")

                if store.appGroups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("No App Groups Yet")
                            .font(.system(size: 13, weight: .medium))
                        Text("Create a group here or drag one Dock app onto another to bundle apps together.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    ForEach(store.appGroups) { group in
                        CoveAppGroupEditorCard(group: group, store: store)
                    }
                }
            } header: {
                Text("Dock Groups")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            store.refreshAppGroups()
        }
    }

    // MARK: - Behavior Tab

    private var behaviorPage: some View {
        Form {
            Section("App Launcher (ZApps)") {
                CoveSettingRow(
                    title: "Use ZApps Instead of macOS Apps",
                    description: "Replaces the Apps icon beside Finder with Cove's built-in Zig + Liquid Glass launcher (⌥Space). 0.79 µs search, ~4× less active RAM, ~6.7× less idle RAM."
                ) {
                    Toggle("", isOn: $store.useZAppsLauncher)
                        .labelsHidden()
                        .onChange(of: store.useZAppsLauncher) { _, enabled in
                            store.applyAndSave()
                            if enabled {
                                store.controller?.model.ensureAppsLauncherTileBesideFinder()
                                store.controller?.relayoutImmediate()
                            }
                        }
                }

                if store.useZAppsLauncher {
                    CoveSettingRow(
                        title: "4–5 Finger Trackpad Pinch",
                        description: "Pinch 4–5 fingers inward on Trackpad to open ZApps and spread outward to close without triggering Show Desktop."
                    ) {
                        Toggle("", isOn: $store.zappsTrackpadPinchEnabled)
                            .labelsHidden()
                            .onChange(of: store.zappsTrackpadPinchEnabled) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Launch ZApps",
                        description: "Open the integrated Zig launcher right away or press ⌥Space anywhere."
                    ) {
                        Button("Open ZApps") {
                            store.controller?.zappsController.toggle()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Dock Tools") {
                CoveSettingRow(
                    title: "Dock-Anchored System HUD",
                    description: "Replaces the macOS Volume, Brightness, and Keyboard Backlight overlay with a unified Liquid Glass notch fused to the center of the Dock."
                ) {
                    Toggle("", isOn: $store.showBezelHUD)
                        .labelsHidden()
                        .onChange(of: store.showBezelHUD) { _, _ in store.applyAndSave() }
                }

                if store.showBezelHUD {
                    CoveSettingRow(
                        title: "Input Source & Caps Lock",
                        description: "Briefly show keyboard language switches (VI/EN) and Caps Lock state in the Dock notch."
                    ) {
                        Toggle("", isOn: $store.bezelHUDInputAndCapsLock)
                            .labelsHidden()
                            .onChange(of: store.bezelHUDInputAndCapsLock) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Bluetooth & Battery Events",
                        description: "Show Bluetooth audio connections with battery level, MagSafe charging, and low battery alerts."
                    ) {
                        Toggle("", isOn: $store.bezelHUDBluetoothAndBattery)
                            .labelsHidden()
                            .onChange(of: store.bezelHUDBluetoothAndBattery) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Live Microphone Privacy",
                        description: "Keep a compact indicator with one-click Mute/Unmute while an app uses your microphone."
                    ) {
                        Toggle("", isOn: $store.bezelHUDLiveMic)
                            .labelsHidden()
                            .onChange(of: store.bezelHUDLiveMic) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Downloads & Finder Progress",
                        description: "Show active Downloads and Finder copies in the notch with one-click handoff to Drop Shelf on completion."
                    ) {
                        Toggle("", isOn: $store.bezelHUDDownloadsActivity)
                            .labelsHidden()
                            .onChange(of: store.bezelHUDDownloadsActivity) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "External Display DDC/CI",
                        description: "Control brightness and fixed-volume HDMI/DisplayPort speakers on external monitors via Apple Silicon IOAVService."
                    ) {
                        Toggle("", isOn: $store.externalDisplayDDCEnabled)
                            .labelsHidden()
                            .onChange(of: store.externalDisplayDDCEnabled) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Preview System HUD",
                        description: "Preview hardware sliders, elongating sun rays, input badges, and live microphone controls."
                    ) {
                        HStack(spacing: 6) {
                            Button("Volume") {
                                store.triggerBezelHUDVolumePreview()
                            }
                            .controlSize(.small)
                            Button("Brightness") {
                                store.triggerBezelHUDBrightnessPreview()
                            }
                            .controlSize(.small)
                            Button("Input") {
                                store.triggerBezelHUDInputPreview()
                            }
                            .controlSize(.small)
                            Button("Mic") {
                                store.triggerBezelHUDMicPreview()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                CoveSettingRow(
                    title: "Hover Window Previews",
                    description: "Show a live Exposé thumbnail strip above open apps on hover. Click to jump to a window or press × to close it."
                ) {
                    Toggle("", isOn: $store.showWindowPreviews)
                        .labelsHidden()
                        .onChange(of: store.showWindowPreviews) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Drop Shelf on File Drag",
                    description: "Reveal a transient Liquid Glass tray near the Dock when dragging files or images so you can switch Spaces and drag them out."
                ) {
                    Toggle("", isOn: $store.showDropShelf)
                        .labelsHidden()
                        .onChange(of: store.showDropShelf) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Open Folder Stacks on Hover",
                    description: "Expand Downloads and folder Smart Stacks with crisp QuickLook thumbnails and direct drag-out on hover or click."
                ) {
                    Toggle("", isOn: $store.stackHoverToOpen)
                        .labelsHidden()
                        .onChange(of: store.stackHoverToOpen) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Privacy Shield",
                    description: "Mask Messages senders and Calendar event titles when screen sharing. Hold ⌥ while hovering to peek."
                ) {
                    Picker("", selection: $store.privacyShieldMode) {
                        Text("Off").tag(Int(DKPrivacyShieldModeOff.rawValue))
                        Text("Auto When Screen Shared").tag(Int(DKPrivacyShieldModeAutoWhenScreenShared.rawValue))
                        Text("Always On").tag(Int(DKPrivacyShieldModeAlwaysOn.rawValue))
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 205)
                    .onChange(of: store.privacyShieldMode) { _, _ in store.applyAndSave() }
                }
            }

            Section("Window Minimize") {
                CoveSettingRow(
                    title: "Minimize Effect",
                    description: "Rendered natively via Metal with zero duplicate animations from the system Dock."
                ) {
                    Picker("", selection: $store.minimizeEffect) {
                        Text("Genie").tag(0)
                        Text("Scale").tag(1)
                        Text("Suck").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .onChange(of: store.minimizeEffect) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Minimize Windows into App Icon",
                    description: "Fold minimized windows directly into their application icon instead of creating window tiles."
                ) {
                    Toggle("", isOn: $store.minimizeToApp)
                        .labelsHidden()
                        .onChange(of: store.minimizeToApp) { _, _ in store.applyAndSave() }
                }
            }

            Section("Autohide & Motion") {
                CoveSettingRow(
                    title: "Completely Suppress macOS Dock",
                    description: "Keeps Apple's Dock permanently hidden (blocking edge hover, fullscreen dig, drags, and ⌥⌘D) while Dock.app stays alive in the background for Spaces, Mission Control, Cmd+Tab, and badges. Restores automatically on quit or crash."
                ) {
                    Toggle("", isOn: $store.suppressStockDock)
                        .labelsHidden()
                        .onChange(of: store.suppressStockDock) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(title: "Automatically Hide and Show Cove") {
                    Toggle("", isOn: $store.autohide)
                        .labelsHidden()
                        .onChange(of: store.autohide) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Auto-Hide in Fullscreen",
                    description: "Automatically hide Cove when an app or video fills the screen."
                ) {
                    Toggle("", isOn: $store.hideInFullscreen)
                        .labelsHidden()
                        .onChange(of: store.hideInFullscreen) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Launch Cove at Login",
                    description: "Starts automatically via launchd (~/Library/LaunchAgents/com.william.cove.plist)."
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                }

                if let err = store.launchAtLoginError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }

                if store.autohide {
                    CoveSettingRow(title: "Auto-Hide Delay") {
                        HStack(spacing: 10) {
                            Slider(value: $store.autohideDelay, in: 0...1, step: 0.05)
                                .frame(width: 170)
                                .onChange(of: store.autohideDelay) { _, _ in store.applyAndSave() }
                            Text(String(format: "%.2f s", store.autohideDelay))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }

                CoveSettingRow(
                    title: "Animate Opening Applications",
                    description: "Parabolic launch bounce for cold app launches."
                ) {
                    Toggle("", isOn: $store.launchAnimation)
                        .labelsHidden()
                        .onChange(of: store.launchAnimation) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Glass Ripple",
                    description: "Glide a reflection along the Dock, animate the active dot and badges, and show a countdown when dragging files."
                ) {
                    Toggle("Glass Ripple", isOn: $store.glassRipple)
                        .labelsHidden()
                        .onChange(of: store.glassRipple) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Press Scale Feedback",
                    description: "Subtle 1.2x spring bounce when clicking Dock tiles."
                ) {
                    Toggle("", isOn: $store.pressScale)
                        .labelsHidden()
                        .onChange(of: store.pressScale) { _, _ in store.applyAndSave() }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Mini Player Tab

    private var miniPlayerPage: some View {
        Form {
            Section("Inline Now Playing") {
                CoveSettingRow(
                    title: "Show Mini Player in Dock",
                    description: "Supports Apple Music, Spotify, SodaMusic, Safari, and all MediaRemote sources. Stays visible across pauses and track transitions, hiding only when no active media remains."
                ) {
                    Toggle("", isOn: $store.showMiniPlayer)
                        .labelsHidden()
                        .onChange(of: store.showMiniPlayer) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(
                    title: "Now Playing",
                    description: store.nowPlayingSummary,
                    descriptionStyle: .subtitle
                ) {
                    statusPill(
                        label: store.nowPlayingStateLabel,
                        icon: store.nowPlayingIsActive ? "waveform" : "minus.circle",
                        color: store.nowPlayingIsActive ? .green : .secondary
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Messages Tab

    private var messagesPage: some View {
        Form {
            Section("Unread Contact Avatars") {
                CoveSettingRow(
                    title: "Show Unread Messages Pill",
                    description: "Expands beside Messages with circular contact avatars, sender names, and unread indicators."
                ) {
                    Toggle("", isOn: $store.showMessagesPill)
                        .labelsHidden()
                        .onChange(of: store.showMessagesPill) { _, _ in store.applyAndSave() }
                }

                CoveSettingRow(title: "Maximum Avatars") {
                    Picker("", selection: $store.maxMessagesAvatars) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 144)
                    .onChange(of: store.maxMessagesAvatars) { _, _ in
                        store.applyAndSave()
                        if store.previewMessagesPill {
                            store.toggleMessagesPreview(true)
                        }
                    }
                }

                CoveSettingRow(
                    title: "Preview Unread Pill on Dock",
                    description: "Displays sample unread contacts live on your Dock so you can check spacing and layout."
                ) {
                    Toggle("", isOn: Binding(
                        get: { store.previewMessagesPill },
                        set: { store.toggleMessagesPreview($0) }
                    ))
                    .labelsHidden()
                }
            }

            Section("Data Access") {
                snapzyPermissionRow(
                    icon: "externaldrive.fill.badge.checkmark",
                    name: "Full Disk Access",
                    description: "Read-only SQLITE_OPEN_READONLY access to ~/Library/Messages/chat.db",
                    granted: store.fullDiskAccessGranted,
                    isRequired: false,
                    actionTitle: store.fullDiskAccessGranted ? "Open Settings" : "Grant",
                    action: store.openFullDiskAccess
                )

                snapzyPermissionRow(
                    icon: "person.crop.circle.fill",
                    name: "Contacts",
                    description: "Optional — resolves real photos and display names instead of silhouettes",
                    granted: store.contactsGranted,
                    isRequired: false,
                    actionTitle: store.contactsAccessDenied ? "Open Settings" : "Grant",
                    action: store.requestContacts
                )
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Calendar Tab (Hover Popover vs Inline in Dock)

    private var calendarPage: some View {
        Form {
            Section("Calendar Integration") {
                CoveSettingRow(
                    title: "Enable Calendar Widget",
                    description: "Inspect your month calendar, upcoming events, and meeting links right from Cove without opening Calendar.app."
                ) {
                    Toggle("", isOn: $store.showCalendarWidget)
                        .labelsHidden()
                        .onChange(of: store.showCalendarWidget) { _, _ in store.applyAndSave() }
                }

                if store.showCalendarWidget {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Display Style")
                                .font(.system(size: 13))
                            Text("Choose between a floating popover on hover/scroll or an always-visible capsule nestled directly inside the Dock.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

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
                    .id("Display Style")

                    Text(store.calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue)
                         ? "Inline in Dock wraps your Calendar icon inside a \(CoveMockupEra.isLiquidGlass ? "Liquid Glass" : "frosted glass") capsule showing your next event and live countdown. Click the text area to open the full month popover or join a meeting link."
                         : "Hover Popover keeps your Dock compact and blooms a \(CoveMockupEra.isLiquidGlass ? "Liquid Glass" : "frosted glass") two-column month & agenda popover when hovering or swiping up on the Calendar icon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if store.showCalendarWidget {
                Section("Display Details") {
                    CoveSettingRow(
                        title: "Show Event Countdown",
                        description: "Display live relative time (e.g. Next · in 18m or Now) for today's upcoming events."
                    ) {
                        Toggle("", isOn: $store.calendarShowCountdown)
                            .labelsHidden()
                            .onChange(of: store.calendarShowCountdown) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Show Lunar Date",
                        description: "Display the Lunar Calendar date (Âm lịch) quietly in the Calendar footer or empty-day capsule."
                    ) {
                        Toggle("", isOn: $store.calendarShowLunarDate)
                            .labelsHidden()
                            .onChange(of: store.calendarShowLunarDate) { _, _ in store.applyAndSave() }
                    }

                    CoveSettingRow(
                        title: "Preview Sample Events on Dock",
                        description: "Injects realistic sample events so you can test both Hover Popover and Inline in Dock live."
                    ) {
                        Toggle("", isOn: Binding(
                            get: { store.previewCalendarEvents },
                            set: { store.toggleCalendarPreview($0) }
                        ))
                        .labelsHidden()
                    }
                }
            }

            Section("Data Access") {
                snapzyPermissionRow(
                    icon: "calendar.badge.clock",
                    name: "Calendar",
                    description: "Read-only EventKit access for real upcoming events, calendar dot colors, and meeting links.",
                    granted: store.calendarGranted,
                    isRequired: false,
                    actionTitle: store.calendarAccessDenied ? "Open Settings" : "Grant",
                    action: store.requestCalendar
                )
            }
        }
        .formStyle(.grouped)
        .onAppear {
            store.refreshLiveStatus()
        }
    }

    // MARK: - Weather Tab (Inline Liquid Glass Pill vs Hover Popover + Open-Meteo Forecast)

    private var weatherPage: some View {
        Form {
            Section("Weather Integration") {
                CoveSettingRow(
                    title: "Enable Weather Widget",
                    description: "Glance at live conditions, thermal range bar, hourly outlook, and 5-day forecast in 1:1 Liquid Glass."
                ) {
                    Toggle("", isOn: $store.showWeatherWidget)
                        .labelsHidden()
                        .onChange(of: store.showWeatherWidget) { _, _ in store.applyAndSave() }
                }

                if store.showWeatherWidget {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Display Style")
                                .font(.system(size: 13))
                            Text("Choose an inline Weather capsule nestled right in the Dock or a floating 2-column popover when hovering Weather.app.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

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
                    .id("Display Style")

                    Text(store.weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue)
                         ? "Inline in Dock pairs the native Weather.app icon and live thermal spectrum bar inside a \(CoveMockupEra.isLiquidGlass ? "Liquid Glass" : "frosted glass") capsule. Click the pill to expand the 2-column hourly and 5-day forecast."
                         : "Hover Popover keeps your Dock compact and blooms the \(CoveMockupEra.isLiquidGlass ? "Liquid Glass" : "frosted glass") two-column Weather forecast when hovering or scrolling up on Weather.app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if store.showWeatherWidget {
                Section("Forecast & Location") {
                    CoveSettingRow(
                        title: "Temperature Unit",
                        description: "Follows macOS regional settings on Auto, or lock explicitly to Celsius or Fahrenheit."
                    ) {
                        Picker("", selection: $store.weatherTempUnit) {
                            Text("Auto").tag(Int(DKWeatherTempUnitAuto.rawValue))
                            Text("°C").tag(Int(DKWeatherTempUnitCelsius.rawValue))
                            Text("°F").tag(Int(DKWeatherTempUnitFahrenheit.rawValue))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 170)
                        .onChange(of: store.weatherTempUnit) { _, _ in
                            store.applyAndSave()
                            store.refreshLiveStatus()
                        }
                    }

                    CoveSettingRow(
                        title: "Location",
                        description: store.weatherLiveSummary,
                        descriptionStyle: .subtitle
                    ) {
                        Picker("", selection: $store.weatherUseCustomCity) {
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

                    CoveSettingRow(
                        title: "Preview Sample Weather on Dock",
                        description: "Injects a sample forecast so you can inspect the Liquid Glass Dock Pill and Popover immediately."
                    ) {
                        Toggle("", isOn: Binding(
                            get: { store.previewWeather },
                            set: { store.toggleWeatherPreview($0) }
                        ))
                        .labelsHidden()
                    }
                }
            }

            Section("Data Access") {
                snapzyPermissionRow(
                    icon: "location.fill",
                    name: "Location Services",
                    description: "Required for Automatic location (uses Apple CoreLocation + CLGeocoder — Cove never sends your IP address to third-party geolocation services). Or pick a Custom City above.",
                    granted: store.locationGranted,
                    isRequired: false,
                    actionTitle: (store.locationGranted || store.locationAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestLocation
                )
            }
        }
        .formStyle(.grouped)
        .onAppear {
            store.refreshLiveStatus()
        }
    }

    // MARK: - Permissions Tab (Exact Snapzy PermissionsSettingsView 1:1)

    private var permissionsPage: some View {
        Form {
            Section("Permissions") {
                Text("Cove runs 100% SIP-safe without injecting code into Apple processes. Grant the permissions below to enable zero-duplicate minimize animations and live Dock integrations.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                snapzyPermissionRow(
                    icon: "hand.raised.fill",
                    name: "Accessibility",
                    description: "Required for zero-duplicate Genie, Scale, and Suck minimize and Mini Player Like sync.",
                    granted: store.accessibilityGranted,
                    isRequired: true,
                    actionTitle: store.accessibilityGranted ? "Open Settings" : "Grant",
                    action: store.openAccessibility
                )

                snapzyPermissionRow(
                    icon: "rectangle.inset.filled.and.person.filled",
                    name: "Screen Recording",
                    description: "Required for crisp 2x Retina window snapshots during Genie minimize animations.",
                    granted: store.screenRecordingGranted,
                    isRequired: true,
                    actionTitle: store.screenRecordingGranted ? "Open Settings" : "Grant",
                    action: store.openScreenRecording
                )

                snapzyPermissionRow(
                    icon: "externaldrive.fill.badge.checkmark",
                    name: "Full Disk Access",
                    description: "Optional — verifies and reads ~/Library/Messages/chat.db in strict read-only mode for the Messages pill.",
                    granted: store.fullDiskAccessGranted,
                    isRequired: false,
                    actionTitle: store.fullDiskAccessGranted ? "Open Settings" : "Grant",
                    action: store.openFullDiskAccess
                )

                snapzyPermissionRow(
                    icon: "calendar.badge.clock",
                    name: "Calendar",
                    description: "Optional — powers live schedule, event dots, and meeting links in Calendar Quick-Peek & Inline Dock Pill.",
                    granted: store.calendarGranted,
                    isRequired: false,
                    actionTitle: (store.calendarGranted || store.calendarAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestCalendar
                )

                snapzyPermissionRow(
                    icon: "location.fill",
                    name: "Location Services",
                    description: "Optional — enables Automatic local weather via Apple CoreLocation (Cove never uses IP geolocation).",
                    granted: store.locationGranted,
                    isRequired: false,
                    actionTitle: (store.locationGranted || store.locationAccessDenied) ? "Open Settings" : "Grant",
                    action: store.requestLocation
                )

                snapzyPermissionRow(
                    icon: "person.crop.circle.fill",
                    name: "Contacts",
                    description: "Optional — resolves real contact photos and names inside the Messages pill.",
                    granted: store.contactsGranted,
                    isRequired: false,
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
        .formStyle(.grouped)
        .onAppear {
            store.refreshLiveStatus()
        }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            if store.selectedTab == .permissions {
                store.refreshLiveStatus()
            }
        }
    }

    private func statusPill(label: String, icon: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(color)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(color.opacity(0.14)))
    }

    private func snapzyPermissionRow(
        icon: String,
        name: String,
        description: String,
        granted: Bool,
        isRequired: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let statusColor: Color = granted ? .green : .orange
        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name)
                        .fontWeight(.medium)
                    if isRequired {
                        Text("Required")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            statusPill(
                label: granted ? "Granted" : "Not Granted",
                icon: granted ? "checkmark.circle.fill" : "xmark.circle.fill",
                color: statusColor
            )

            Button(actionTitle, action: action)
                .controlSize(.small)
        }
        .id(name)
    }
}

// MARK: - Snapzy 1:1 Split View & Toolbar Hardening

private struct CoveSidebarToggleRemovalModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

private struct CoveNonCollapsibleSplitViewBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(from: view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { configure(from: nsView) }
    }

    private func configure(from view: NSView) {
        guard let window = view.window else { return }
        CoveSettingsBridge.enforceNonCollapsibleSidebar(on: window)
    }
}

// MARK: - Objective-C Bridge (Snapzy PreferencesWindowController 1:1)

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
        (win as? CoveSettingsWindow)?.dockController = controller
        self.window = win
        if win.windowNumber > 0 {
            let wid = CGWindowID(win.windowNumber)
            if controller.windowMinimizeManager.entry(forWindowID: wid) != nil {
                controller.windowMinimizeManager.restoreMinimizedWindow(withID: wid, shiftHeld: false, controlHeld: false)
                Self.enforceNonCollapsibleSidebar(on: win)
                return
            }
        }
        controller.windowMinimizeManager.removeMinimizedEntry(forInProcessWindow: win, animated: true)
        if !win.isVisible {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        Self.enforceNonCollapsibleSidebar(on: win)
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

    static func enforceNonCollapsibleSidebar(on window: NSWindow) {
        DispatchQueue.main.async {
            func findSplit(_ v: NSView) -> NSSplitView? {
                if let sv = v as? NSSplitView { return sv }
                for sub in v.subviews {
                    if let found = findSplit(sub) { return found }
                }
                return nil
            }
            if let root = window.contentView,
               let sv = findSplit(root),
               let svc = sv.delegate as? NSSplitViewController,
               let sidebarItem = svc.splitViewItems.first {
                sidebarItem.canCollapse = false
                if sidebarItem.isCollapsed {
                    sidebarItem.isCollapsed = false
                }
            }
            // Strip any system-injected sidebar toggle toolbar item on macOS 26 so the sidebar
            // stays permanently fixed like Snapzy Preferences.
            if let toolbar = window.toolbar {
                for idx in stride(from: toolbar.items.count - 1, through: 0, by: -1) {
                    let ident = toolbar.items[idx].itemIdentifier
                    if ident == .toggleSidebar || ident.rawValue.localizedCaseInsensitiveContains("sidebar") {
                        toolbar.removeItem(at: idx)
                    }
                }
            }
        }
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
