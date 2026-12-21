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
        .init(tab: .appearance, section: "Position & Size", title: "Position on Screen", keywords: ["left", "bottom", "right", "edge", "orientation"]),
        .init(tab: .appearance, section: "Position & Size", title: "Icon Size", keywords: ["tile", "scale", "pixels", "pt"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnification", keywords: ["fisheye", "hover", "zoom", "wave"]),
        .init(tab: .appearance, section: "Position & Size", title: "Magnified Size", keywords: ["large", "zoom", "max"]),
        .init(tab: .appearance, section: "Position & Size", title: "Automatically Hide and Show Dock", keywords: ["autohide", "auto hide", "hide", "show", "edge"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show Indicators for Open Apps", keywords: ["dot", "running", "active"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Show Suggested and Recent Apps", keywords: ["recents", "history"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Dim Hidden Application Icons", keywords: ["hidden", "opacity", "blur", "dim"]),
        .init(tab: .appearance, section: "Indicators & Apps", title: "Festive Finder Icon", keywords: ["christmas", "santa", "hat", "scarf", "finder", "holiday", "noel"]),

        .init(tab: .appGroups, section: "Opening Style", title: "Default Group Style", keywords: ["group", "folder", "glass", "grid", "radial", "arc", "fan", "ios", "pages"]),
        .init(tab: .appGroups, section: "Dock Groups", title: "Dock Groups", keywords: ["group", "bundle", "folder", "apps", "add", "delete", "rename", "ungroup"]),

        .init(tab: .behavior, section: "Dock Tools", title: "Hover Window Previews", keywords: ["expose", "thumbnails", "windows", "preview", "close", "hover"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Drop Shelf on File Drag", keywords: ["yoink", "dropover", "shelf", "drag", "drop", "files", "hold"]),
        .init(tab: .behavior, section: "Dock Tools", title: "Open Folder Stacks on Hover", keywords: ["downloads", "stack", "fan", "grid", "quicklook", "hover"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize Effect", keywords: ["genie", "scale", "suck", "metal", "animation"]),
        .init(tab: .behavior, section: "Window Minimize", title: "Minimize Windows into App Icon", keywords: ["fold", "collapse"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Automatically Hide and Show Cove", keywords: ["autohide", "edge"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-Hide in Fullscreen", keywords: ["fullscreen", "video", "game", "hide"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Launch Cove at Login", keywords: ["launchd", "login", "startup", "boot", "launch agent"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Auto-Hide Delay", keywords: ["delay", "seconds"]),
        .init(tab: .behavior, section: "Autohide & Motion", title: "Animate Opening Applications", keywords: ["bounce", "launch", "jump"]),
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
    @Published var autohide: Bool = false
    @Published var hideInFullscreen: Bool = true
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String? = nil
    @Published var autohideDelay: Double = 0.2
    @Published var launchAnimation: Bool = true
    @Published var pressScale: Bool = false
    @Published var showWindowPreviews: Bool = true
    @Published var showDropShelf: Bool = true
    @Published var stackHoverToOpen: Bool = true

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
            autohide = p.autohide
            hideInFullscreen = p.hideInFullscreen
            launchAtLogin = DKPreferences.isLaunchAtLoginEnabled()
            autohideDelay = Double(p.autohideDelay)
            launchAnimation = p.launchAnimation
            pressScale = p.enablePressScale
            showWindowPreviews = p.showWindowPreviews
            showDropShelf = p.showDropShelf
            stackHoverToOpen = p.stackHoverToOpen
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
        refreshAppGroups()
        if installedApps.isEmpty {
            loadInstalledAppsCatalog()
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
            weatherLiveSummary = "\(wSnap.cityName) · \(tempStr) \(wSnap.conditionName)"
        } else {
            weatherLiveSummary = "Automatic local forecast (Open-Meteo)"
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
        p.autohide = autohide
        p.hideInFullscreen = hideInFullscreen
        p.autohideDelay = Float(autohideDelay)
        p.launchAnimation = launchAnimation
        p.enablePressScale = pressScale
        p.showWindowPreviews = showWindowPreviews
        p.showDropShelf = showDropShelf
        p.stackHoverToOpen = stackHoverToOpen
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

// MARK: - Snapzy 1:1 Visual Option Tile & Mini Desktop (Position Picker)

private struct CoveVisualOptionTile<Thumbnail: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private static var thumbnailSize: CGSize { CGSize(width: 86, height: 58) }
    private static var ringInset: CGFloat { 3.5 }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail()
                    .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
                    .clipShape(CoveRadius.rect(CoveRadius.tile))
                    .overlay {
                        CoveRadius.rect(CoveRadius.tile)
                            .strokeBorder(hairlineColor, lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .brightness(isHovering && !isSelected ? 0.04 : 0)
                    .padding(Self.ringInset)
                    .overlay {
                        CoveRadius.rect(CoveRadius.tile + Self.ringInset)
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            .opacity(isSelected ? 1 : 0)
                    }

                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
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
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }
}

// MARK: - 1:1 Realistic Cove Settings Mockups (Real Wallpaper + Liquid Glass)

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
        candidateURLs.append(URL(fileURLWithPath: "/System/Library/Wallpapers/.default/DefaultAerial.jpg"))
        candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sequoia.heic"))
        candidateURLs.append(URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"))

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
                kCGImageSourceThumbnailMaxPixelSize: 220,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                cachedImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                return cachedImage
            }
        }
        return nil
    }
}

private struct CoveMiniDesktopBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let img = CoveMiniDesktopWallpaperCache.shared.thumbnailImage() {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    // Atmospheric deep Tahoe twilight ocean fallback when no desktop image file is available
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.14, blue: 0.24),
                            Color(red: 0.04, green: 0.21, blue: 0.30),
                            Color(red: 0.03, green: 0.12, blue: 0.20),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [Color(red: 0.16, green: 0.44, blue: 0.56).opacity(0.45), Color.clear],
                        center: UnitPoint(x: 0.28, y: 0.22),
                        startRadius: 2,
                        endRadius: 56
                    )
                }

                // Subtle vignette so frosted Liquid Glass specular rims remain crisp on any wallpaper
                LinearGradient(
                    colors: [Color.black.opacity(0.06), Color.clear, Color.black.opacity(0.18)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private enum CoveMiniAppTheme {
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
    case terminal
    case group2x2
    case trash
}

private struct CoveMiniAppSquircle: View {
    let theme: CoveMiniAppTheme
    var size: CGFloat = 7.5

    var body: some View {
        let r = max(1.4, size * 0.24)
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        ZStack {
            iconBody(cornerRadius: r)
            // Subtle macOS icon top sheen + hairline depth edge
            shape
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            shape
                .strokeBorder(Color.white.opacity(theme == .group2x2 ? 0.52 : 0.20), lineWidth: 0.4)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .shadow(color: Color.black.opacity(0.32), radius: 1.0, y: 0.6)
    }

    @ViewBuilder
    private func iconBody(cornerRadius: CGFloat) -> some View {
        switch theme {
        case .finder:
            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(red: 0.20, green: 0.62, blue: 0.98), Color(red: 0.10, green: 0.44, blue: 0.88)],
                    startPoint: .top, endPoint: .bottom
                )
                Color(white: 0.94)
            }
        case .safari:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.24, green: 0.68, blue: 0.98), Color(red: 0.08, green: 0.40, blue: 0.86)],
                    startPoint: .top, endPoint: .bottom
                )
                Circle()
                    .strokeBorder(Color.white.opacity(0.82), lineWidth: max(0.55, size * 0.09))
                    .padding(size * 0.18)
            }
        case .messages:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.34, green: 0.90, blue: 0.45), Color(red: 0.14, green: 0.72, blue: 0.28)],
                    startPoint: .top, endPoint: .bottom
                )
                Ellipse()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: size * 0.56, height: size * 0.42)
            }
        case .calendar:
            VStack(spacing: 0) {
                Color(red: 0.95, green: 0.24, blue: 0.22)
                    .frame(height: size * 0.30)
                ZStack {
                    Color(white: 0.97)
                    RoundedRectangle(cornerRadius: 0.6)
                        .fill(Color(white: 0.18))
                        .frame(width: size * 0.42, height: size * 0.22)
                }
            }
        case .weather:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.22, green: 0.56, blue: 0.94), Color(red: 0.12, green: 0.34, blue: 0.72)],
                    startPoint: .top, endPoint: .bottom
                )
                Circle()
                    .fill(Color(red: 1.0, green: 0.82, blue: 0.22))
                    .frame(width: size * 0.40, height: size * 0.40)
                    .offset(x: size * 0.14, y: -size * 0.12)
                Capsule()
                    .fill(Color.white.opacity(0.94))
                    .frame(width: size * 0.58, height: size * 0.30)
                    .offset(x: -size * 0.08, y: size * 0.14)
            }
        case .notes:
            VStack(spacing: 0) {
                Color(red: 0.98, green: 0.78, blue: 0.16)
                    .frame(height: size * 0.28)
                ZStack {
                    Color(white: 0.97)
                    VStack(spacing: max(0.8, size * 0.14)) {
                        Rectangle().fill(Color.black.opacity(0.14)).frame(height: 0.45)
                        Rectangle().fill(Color.black.opacity(0.14)).frame(height: 0.45)
                    }
                    .padding(.horizontal, size * 0.16)
                }
            }
        case .mail:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.54, blue: 0.96), Color(red: 0.24, green: 0.72, blue: 0.98)],
                    startPoint: .top, endPoint: .bottom
                )
                RoundedRectangle(cornerRadius: 0.7)
                    .fill(Color.white.opacity(0.92))
                    .frame(width: size * 0.62, height: size * 0.42)
            }
        case .music:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.98, green: 0.34, blue: 0.44), Color(red: 0.90, green: 0.16, blue: 0.30)],
                    startPoint: .top, endPoint: .bottom
                )
                Circle()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: size * 0.26, height: size * 0.26)
                    .offset(x: -size * 0.06, y: size * 0.10)
            }
        case .photos:
            ZStack {
                Color(white: 0.97)
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                Color(red: 0.98, green: 0.40, blue: 0.30),
                                Color(red: 0.98, green: 0.78, blue: 0.22),
                                Color(red: 0.34, green: 0.82, blue: 0.48),
                                Color(red: 0.24, green: 0.62, blue: 0.96),
                                Color(red: 0.70, green: 0.42, blue: 0.94),
                                Color(red: 0.98, green: 0.40, blue: 0.30),
                            ],
                            center: .center
                        ),
                        lineWidth: max(1.1, size * 0.20)
                    )
                    .padding(size * 0.20)
            }
        case .settings:
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.64), Color(white: 0.42)],
                    startPoint: .top, endPoint: .bottom
                )
                Circle()
                    .strokeBorder(Color(white: 0.92), lineWidth: max(0.8, size * 0.14))
                    .padding(size * 0.24)
            }
        case .terminal:
            ZStack {
                Color(white: 0.14)
                Capsule()
                    .fill(Color.white.opacity(0.86))
                    .frame(width: size * 0.36, height: max(0.7, size * 0.11))
                    .offset(x: -size * 0.08, y: -size * 0.06)
            }
        case .group2x2:
            ZStack {
                Color(red: 0.10, green: 0.14, blue: 0.20).opacity(0.62)
                VStack(spacing: max(0.8, size * 0.10)) {
                    HStack(spacing: max(0.8, size * 0.10)) {
                        RoundedRectangle(cornerRadius: 0.6).fill(Color(red: 0.22, green: 0.62, blue: 0.98)).frame(width: size * 0.30, height: size * 0.30)
                        RoundedRectangle(cornerRadius: 0.6).fill(Color(red: 0.98, green: 0.78, blue: 0.18)).frame(width: size * 0.30, height: size * 0.30)
                    }
                    HStack(spacing: max(0.8, size * 0.10)) {
                        RoundedRectangle(cornerRadius: 0.6).fill(Color(red: 0.96, green: 0.30, blue: 0.40)).frame(width: size * 0.30, height: size * 0.30)
                        RoundedRectangle(cornerRadius: 0.6).fill(Color(red: 0.30, green: 0.84, blue: 0.44)).frame(width: size * 0.30, height: size * 0.30)
                    }
                }
            }
        case .trash:
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.82), Color(white: 0.56)],
                    startPoint: .top, endPoint: .bottom
                )
                Rectangle()
                    .fill(Color(white: 0.38))
                    .frame(width: size * 0.48, height: size * 0.10)
                    .offset(y: -size * 0.22)
            }
        }
    }
}

private struct CoveMiniGlassSurface: View {
    let cornerRadius: CGFloat
    var darkStrength: Double = 0.52

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color(red: 0.06, green: 0.10, blue: 0.16).opacity(darkStrength))
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.05), Color.white.opacity(0.09)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.58), Color.white.opacity(0.18), Color.white.opacity(0.36)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.65
            )
        }
    }
}

private struct CoveMiniDesktopPositionThumbnail: View {
    /// 0 = bottom, 1 = left, 2 = right
    let orientation: Int

    var body: some View {
        ZStack(alignment: .top) {
            CoveMiniDesktopBackdrop()

            // Subtle translucent macOS menu bar
            HStack(spacing: 3) {
                Circle().fill(Color.white.opacity(0.88)).frame(width: 2.0, height: 2.0)
                Capsule().fill(Color.white.opacity(0.58)).frame(width: 7, height: 1.4)
                Capsule().fill(Color.white.opacity(0.38)).frame(width: 5, height: 1.4)
                Spacer(minLength: 0)
                Capsule().fill(Color.white.opacity(0.75)).frame(width: 8, height: 1.4)
            }
            .padding(.horizontal, 5)
            .frame(height: 5.5)
            .background(Color.black.opacity(0.34))

            dockOverlay
        }
    }

    @ViewBuilder
    private var dockOverlay: some View {
        let verticalApps: [CoveMiniAppTheme] = [.finder, .safari, .messages, .calendar]
        let horizontalApps: [CoveMiniAppTheme] = [.finder, .safari, .messages, .calendar, .music]

        if orientation == 1 || orientation == 2 {
            HStack {
                if orientation == 2 { Spacer(minLength: 0) }
                VStack(spacing: 2.0) {
                    ForEach(0..<verticalApps.count, id: \.self) { idx in
                        CoveMiniAppSquircle(theme: verticalApps[idx], size: 5.4)
                    }
                    Rectangle().fill(Color.white.opacity(0.28)).frame(width: 4.4, height: 0.5)
                    CoveMiniAppSquircle(theme: .trash, size: 5.4)
                }
                .padding(.vertical, 2.5)
                .padding(.horizontal, 2.2)
                .background(CoveMiniGlassSurface(cornerRadius: 3.4, darkStrength: 0.56))
                .shadow(color: .black.opacity(0.35), radius: 2.5, y: 1)
                .padding(orientation == 1 ? .leading : .trailing, 3.5)
                .padding(.top, 5)
                if orientation == 1 { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack {
                Spacer(minLength: 0)
                HStack(spacing: 2.2) {
                    ForEach(0..<horizontalApps.count, id: \.self) { idx in
                        CoveMiniAppSquircle(theme: horizontalApps[idx], size: 5.8)
                    }
                    Rectangle().fill(Color.white.opacity(0.28)).frame(width: 0.5, height: 4.8)
                    CoveMiniAppSquircle(theme: .trash, size: 5.8)
                }
                .padding(.horizontal, 3.2)
                .padding(.vertical, 2.2)
                .background(CoveMiniGlassSurface(cornerRadius: 3.6, darkStrength: 0.56))
                .shadow(color: .black.opacity(0.35), radius: 2.5, y: 1)
                .padding(.bottom, 3.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct CoveMiniGroupStyleThumbnail: View {
    let isRadialArc: Bool

    var body: some View {
        ZStack {
            CoveMiniDesktopBackdrop()

            if isRadialArc {
                // 1:1 Cove Radial Arc: razor-sharp floating squircles along a smooth circular arc (zero cartoon cone)
                ZStack {
                    RadialGradient(
                        colors: [Color.white.opacity(0.14), Color.clear],
                        center: UnitPoint(x: 0.5, y: 0.62),
                        startRadius: 2,
                        endRadius: 32
                    )

                    let arcThemes: [CoveMiniAppTheme] = [.safari, .notes, .music, .messages, .photos]
                    let anglesDeg: [Double] = [-54, -27, 0, 27, 54]
                    let cx: CGFloat = 43
                    let cy: CGFloat = 44
                    let radius: CGFloat = 26

                    ForEach(0..<arcThemes.count, id: \.self) { idx in
                        let rad = anglesDeg[idx] * .pi / 180.0
                        let px = cx + CGFloat(sin(rad)) * radius
                        let py = cy - CGFloat(cos(rad)) * radius
                        CoveMiniAppSquircle(theme: arcThemes[idx], size: 8.6)
                            .rotationEffect(.degrees(anglesDeg[idx] * 0.45))
                            .position(x: px, y: py)
                    }
                }
            } else {
                // 1:1 Cove Glass Grid: neutral frosted Liquid Glass 3x3 container + 2-dot page indicator
                let gridThemes: [CoveMiniAppTheme] = [
                    .calendar, .mail, .safari,
                    .notes, .music, .photos,
                    .messages, .settings, .terminal,
                ]
                VStack(spacing: 2.4) {
                    VStack(spacing: 2.2) {
                        ForEach(0..<3, id: \.self) { row in
                            HStack(spacing: 2.2) {
                                ForEach(0..<3, id: \.self) { col in
                                    CoveMiniAppSquircle(theme: gridThemes[row * 3 + col], size: 7.4)
                                }
                            }
                        }
                    }

                    HStack(spacing: 2.2) {
                        Circle().fill(Color.white.opacity(0.92)).frame(width: 1.9, height: 1.9)
                        Circle().fill(Color.white.opacity(0.35)).frame(width: 1.9, height: 1.9)
                    }
                }
                .padding(.horizontal, 4.2)
                .padding(.top, 3.8)
                .padding(.bottom, 2.8)
                .background(CoveMiniGlassSurface(cornerRadius: 7.0, darkStrength: 0.56))
                .shadow(color: .black.opacity(0.38), radius: 4, y: 2)
                .position(x: 43, y: 22.5)
            }

            // 1:1 Miniature Cove Liquid Glass Dock bar with centered 2x2 App Group tile
            VStack {
                Spacer(minLength: 0)
                HStack(spacing: 2.4) {
                    CoveMiniAppSquircle(theme: .finder, size: 5.8)
                    CoveMiniAppSquircle(theme: .safari, size: 5.8)
                    CoveMiniAppSquircle(theme: .group2x2, size: 6.4)
                    CoveMiniAppSquircle(theme: .messages, size: 5.8)
                    Rectangle().fill(Color.white.opacity(0.28)).frame(width: 0.5, height: 4.8)
                    CoveMiniAppSquircle(theme: .trash, size: 5.8)
                }
                .padding(.horizontal, 3.6)
                .padding(.vertical, 2.2)
                .background(CoveMiniGlassSurface(cornerRadius: 3.6, darkStrength: 0.56))
                .shadow(color: .black.opacity(0.35), radius: 2.5, y: 1)
                .padding(.bottom, 3.0)
            }
        }
    }
}

private struct CoveMiniCalendarStyleThumbnail: View {
    let isInline: Bool

    var body: some View {
        ZStack {
            CoveMiniDesktopBackdrop()

            if isInline {
                // 1:1 Inline Liquid Glass Calendar capsule directly inside Cove's Dock bar
                VStack {
                    Spacer(minLength: 0)
                    HStack(spacing: 2.8) {
                        CoveMiniAppSquircle(theme: .finder, size: 7.4)

                        // Nested 1:1 Liquid Glass Calendar capsule
                        HStack(spacing: 3.2) {
                            CoveMiniAppSquircle(theme: .calendar, size: 7.8)

                            HStack(spacing: 2.4) {
                                Capsule()
                                    .fill(Color(red: 0.12, green: 0.58, blue: 1.0))
                                    .frame(width: 1.5, height: 7.4)
                                VStack(alignment: .leading, spacing: 1.8) {
                                    Capsule().fill(Color.white.opacity(0.94)).frame(width: 19, height: 1.7)
                                    Capsule().fill(Color.white.opacity(0.50)).frame(width: 13, height: 1.3)
                                }
                            }
                            .padding(.horizontal, 3.2)
                            .padding(.vertical, 1.8)
                            .background(
                                RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                        }
                        .padding(.leading, 2.2)
                        .padding(.trailing, 2.6)
                        .padding(.vertical, 2.0)
                        .background(CoveMiniGlassSurface(cornerRadius: 4.4, darkStrength: 0.44))

                        CoveMiniAppSquircle(theme: .notes, size: 7.4)
                    }
                    .padding(.horizontal, 3.8)
                    .padding(.vertical, 2.6)
                    .background(CoveMiniGlassSurface(cornerRadius: 5.4, darkStrength: 0.56))
                    .shadow(color: .black.opacity(0.38), radius: 3.5, y: 1.5)
                    .padding(.bottom, 6.0)
                }
            } else {
                // 1:1 Floating 2-column Liquid Glass Calendar Quick-Peek popover above Dock
                VStack(spacing: 0) {
                    HStack(spacing: 4.5) {
                        // Left mini month grid
                        VStack(spacing: 2.2) {
                            HStack(spacing: 0) {
                                Capsule().fill(Color(red: 0.98, green: 0.30, blue: 0.26)).frame(width: 11, height: 1.8)
                                Spacer(minLength: 0)
                            }
                            ForEach(0..<3, id: \.self) { row in
                                HStack(spacing: 2.4) {
                                    ForEach(0..<4, id: \.self) { col in
                                        Circle()
                                            .fill((row == 1 && col == 2) ? Color(red: 0.98, green: 0.28, blue: 0.24) : Color.white.opacity(0.54))
                                            .frame(width: 2.5, height: 2.5)
                                    }
                                }
                            }
                        }
                        .frame(width: 21)

                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 0.5, height: 19)

                        // Right upcoming agenda rows
                        VStack(alignment: .leading, spacing: 3.5) {
                            HStack(spacing: 2.4) {
                                Capsule().fill(Color(red: 0.16, green: 0.60, blue: 1.0)).frame(width: 1.5, height: 6.2)
                                VStack(alignment: .leading, spacing: 1.4) {
                                    Capsule().fill(Color.white.opacity(0.92)).frame(width: 17, height: 1.6)
                                    Capsule().fill(Color.white.opacity(0.46)).frame(width: 11, height: 1.2)
                                }
                            }
                            HStack(spacing: 2.4) {
                                Capsule().fill(Color(red: 0.24, green: 0.82, blue: 0.44)).frame(width: 1.5, height: 6.2)
                                VStack(alignment: .leading, spacing: 1.4) {
                                    Capsule().fill(Color.white.opacity(0.86)).frame(width: 14, height: 1.6)
                                    Capsule().fill(Color.white.opacity(0.42)).frame(width: 9, height: 1.2)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6.0)
                    .padding(.vertical, 5.0)
                    .background(CoveMiniGlassSurface(cornerRadius: 6.8, darkStrength: 0.58))
                    .shadow(color: .black.opacity(0.40), radius: 4, y: 2)
                    .padding(.top, 6.0)

                    Spacer(minLength: 0)

                    HStack(spacing: 2.6) {
                        CoveMiniAppSquircle(theme: .finder, size: 5.8)
                        CoveMiniAppSquircle(theme: .calendar, size: 6.4)
                        CoveMiniAppSquircle(theme: .messages, size: 5.8)
                        Rectangle().fill(Color.white.opacity(0.28)).frame(width: 0.5, height: 4.8)
                        CoveMiniAppSquircle(theme: .trash, size: 5.8)
                    }
                    .padding(.horizontal, 3.8)
                    .padding(.vertical, 2.2)
                    .background(CoveMiniGlassSurface(cornerRadius: 3.6, darkStrength: 0.56))
                    .padding(.bottom, 3.0)
                }
            }
        }
    }
}

private struct CoveMiniWeatherStyleThumbnail: View {
    let isInline: Bool

    var body: some View {
        ZStack {
            CoveMiniDesktopBackdrop()

            if isInline {
                // 1:1 Inline Liquid Glass Weather capsule with Weather.app icon + thermal spectrum bar
                VStack {
                    Spacer(minLength: 0)
                    HStack(spacing: 2.8) {
                        CoveMiniAppSquircle(theme: .finder, size: 7.4)

                        HStack(spacing: 3.0) {
                            CoveMiniAppSquircle(theme: .weather, size: 7.8)

                            ZStack {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.98, green: 0.58, blue: 0.18), Color(red: 0.34, green: 0.84, blue: 0.72)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(width: 1.8, height: 7.6)
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 2.5, height: 2.5)
                                    .offset(y: -1.4)
                            }

                            VStack(alignment: .leading, spacing: 1.8) {
                                Capsule().fill(Color.white.opacity(0.94)).frame(width: 19, height: 1.7)
                                Capsule().fill(Color.white.opacity(0.52)).frame(width: 14, height: 1.3)
                            }
                        }
                        .padding(.horizontal, 3.0)
                        .padding(.vertical, 2.0)
                        .background(CoveMiniGlassSurface(cornerRadius: 4.4, darkStrength: 0.44))

                        CoveMiniAppSquircle(theme: .messages, size: 7.4)
                    }
                    .padding(.horizontal, 3.8)
                    .padding(.vertical, 2.6)
                    .background(CoveMiniGlassSurface(cornerRadius: 5.4, darkStrength: 0.56))
                    .shadow(color: .black.opacity(0.38), radius: 3.5, y: 1.5)
                    .padding(.bottom, 6.0)
                }
            } else {
                // 1:1 Floating 2-column Liquid Glass Weather popover above Dock
                VStack(spacing: 0) {
                    HStack(spacing: 4.5) {
                        VStack(alignment: .leading, spacing: 3.0) {
                            HStack(spacing: 2.5) {
                                Circle()
                                    .fill(Color(red: 1.0, green: 0.82, blue: 0.24))
                                    .frame(width: 4.8, height: 4.8)
                                Capsule().fill(Color.white.opacity(0.94)).frame(width: 12, height: 2.5)
                            }
                            HStack(spacing: 2.4) {
                                ForEach(0..<3, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                        .fill(Color.white.opacity(0.16))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.4)
                                        )
                                        .frame(width: 5.5, height: 8.5)
                                }
                            }
                        }
                        .frame(width: 22)

                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 0.5, height: 19)

                        VStack(alignment: .leading, spacing: 3.6) {
                            ForEach(0..<3, id: \.self) { idx in
                                HStack(spacing: 2.2) {
                                    Circle().fill(Color.white.opacity(0.55)).frame(width: 2.0, height: 2.0)
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color(red: 0.34, green: 0.84, blue: 0.72), Color(red: 0.98, green: 0.58, blue: 0.22)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: idx == 1 ? 16 : 13, height: 2.0)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6.0)
                    .padding(.vertical, 5.0)
                    .background(CoveMiniGlassSurface(cornerRadius: 6.8, darkStrength: 0.58))
                    .shadow(color: .black.opacity(0.40), radius: 4, y: 2)
                    .padding(.top, 6.0)

                    Spacer(minLength: 0)

                    HStack(spacing: 2.6) {
                        CoveMiniAppSquircle(theme: .finder, size: 5.8)
                        CoveMiniAppSquircle(theme: .weather, size: 6.4)
                        CoveMiniAppSquircle(theme: .messages, size: 5.8)
                        Rectangle().fill(Color.white.opacity(0.28)).frame(width: 0.5, height: 4.8)
                        CoveMiniAppSquircle(theme: .trash, size: 5.8)
                    }
                    .padding(.horizontal, 3.8)
                    .padding(.vertical, 2.2)
                    .background(CoveMiniGlassSurface(cornerRadius: 3.6, darkStrength: 0.56))
                    .padding(.bottom, 3.0)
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
                Text("C · Objective-C · Metal · SwiftUI")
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
            Section("Position & Size") {
                CoveSettingRow(
                    title: "Position on Screen",
                    description: "Anchor Cove along the left, bottom, or right screen edge.",
                    alignment: .top
                ) {
                    HStack(spacing: 10) {
                        CoveVisualOptionTile(title: "Left", isSelected: store.orientation == 1) {
                            store.orientation = 1
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 1)
                        }

                        CoveVisualOptionTile(title: "Bottom", isSelected: store.orientation == 0) {
                            store.orientation = 0
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 0)
                        }

                        CoveVisualOptionTile(title: "Right", isSelected: store.orientation == 2) {
                            store.orientation = 2
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniDesktopPositionThumbnail(orientation: 2)
                        }
                    }
                }

                CoveSettingRow(title: "Icon Size") {
                    HStack(spacing: 10) {
                        Slider(value: $store.tileSize, in: 28...96, step: 1)
                            .frame(width: 170)
                            .onChange(of: store.tileSize) { _, _ in store.applyAndSave() }
                        Text("\(Int(store.tileSize.rounded())) pt")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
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

                CoveSettingRow(title: "Show Suggested and Recent Apps") {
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
        }
        .formStyle(.grouped)
    }

    // MARK: - App Groups Tab (iOS 9/Page Groups + Glass Grid / Radial Arc Styles)

    private var appGroupsPage: some View {
        Form {
            Section("Opening Style") {
                CoveSettingRow(
                    title: "Default Group Style",
                    description: "Choose how Dock app groups expand when clicked. You can also override the opening style per group.",
                    alignment: .top
                ) {
                    HStack(spacing: 12) {
                        CoveVisualOptionTile(
                            title: "Glass Grid",
                            isSelected: store.appGroupStyle == Int(DKAppGroupOpenStyleGlassGrid.rawValue)
                        ) {
                            store.appGroupStyle = Int(DKAppGroupOpenStyleGlassGrid.rawValue)
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniGroupStyleThumbnail(isRadialArc: false)
                        }

                        CoveVisualOptionTile(
                            title: "Radial Arc",
                            isSelected: store.appGroupStyle == Int(DKAppGroupOpenStyleRadialArc.rawValue)
                        ) {
                            store.appGroupStyle = Int(DKAppGroupOpenStyleRadialArc.rawValue)
                            store.applyAndSave()
                        } thumbnail: {
                            CoveMiniGroupStyleThumbnail(isRadialArc: true)
                        }
                    }
                }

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
            Section("Dock Tools") {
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
                    CoveSettingRow(
                        title: "Display Style",
                        description: "Choose between a floating Liquid Glass popover on hover/scroll or an always-visible capsule nestled directly inside the Dock like Messages and Mini Player.",
                        alignment: .top
                    ) {
                        HStack(spacing: 12) {
                            CoveVisualOptionTile(
                                title: "Hover Popover",
                                isSelected: store.calendarDisplayStyle == Int(DKCalendarDisplayStylePopover.rawValue)
                            ) {
                                store.calendarDisplayStyle = Int(DKCalendarDisplayStylePopover.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniCalendarStyleThumbnail(isInline: false)
                            }

                            CoveVisualOptionTile(
                                title: "Inline in Dock",
                                isSelected: store.calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue)
                            ) {
                                store.calendarDisplayStyle = Int(DKCalendarDisplayStyleInlineDock.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniCalendarStyleThumbnail(isInline: true)
                            }
                        }
                    }

                    Text(store.calendarDisplayStyle == Int(DKCalendarDisplayStyleInlineDock.rawValue)
                         ? "Inline in Dock wraps your Calendar icon inside a 1:1 Liquid Glass capsule showing your next event and live countdown. Click the text area to open the full month popover or join a meeting link."
                         : "Hover Popover keeps your Dock compact and blooms a 1:1 Liquid Glass two-column month & agenda popover when hovering or swiping up on the Calendar icon.")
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
                    CoveSettingRow(
                        title: "Display Style",
                        description: "Choose a creative Liquid Glass pill nestled right in the Dock or a floating popover when hovering Weather.app.",
                        alignment: .top
                    ) {
                        HStack(spacing: 12) {
                            CoveVisualOptionTile(
                                title: "Hover Popover",
                                isSelected: store.weatherDisplayStyle == Int(DKWeatherDisplayStylePopover.rawValue)
                            ) {
                                store.weatherDisplayStyle = Int(DKWeatherDisplayStylePopover.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniWeatherStyleThumbnail(isInline: false)
                            }

                            CoveVisualOptionTile(
                                title: "Inline in Dock",
                                isSelected: store.weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue)
                            ) {
                                store.weatherDisplayStyle = Int(DKWeatherDisplayStyleInlineDock.rawValue)
                                store.applyAndSave()
                            } thumbnail: {
                                CoveMiniWeatherStyleThumbnail(isInline: true)
                            }
                        }
                    }

                    Text(store.weatherDisplayStyle == Int(DKWeatherDisplayStyleInlineDock.rawValue)
                         ? "Inline in Dock pairs the native Weather.app icon and live thermal spectrum bar inside a 1:1 Liquid Glass capsule. Click the pill to expand the 2-column hourly and 5-day forecast."
                         : "Hover Popover keeps your Dock compact and blooms the 1:1 Liquid Glass two-column Weather forecast when hovering or scrolling up on Weather.app.")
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
                    description: "Optional — enables exact GPS/Wi-Fi city detection. Without it, Cove detects your city automatically via IP.",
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
                    description: "Optional — refines local city coordinates for Cove's Liquid Glass Weather Pill & Popover.",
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
        self.window = win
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
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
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
