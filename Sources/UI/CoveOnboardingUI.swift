import AppKit
import CoreGraphics
import EventKit
import SwiftUI

// MARK: - Snapzy 1:1 Dark Liquid Glass Onboarding Tokens

private enum CoveSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 10
    static let xl: CGFloat = 12
    static let xxl: CGFloat = 16
    static let xxxl: CGFloat = 20
    static let huge: CGFloat = 24
    static let giant: CGFloat = 32
}

private enum CoveGlassInk {
    static let primary = Color.white
    static let body = Color.white.opacity(0.80)
    static let muted = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.36)

    static let hairline = Color.white.opacity(0.10)
    static let hairlineStrong = Color.white.opacity(0.18)

    static let fillQuiet = Color.white.opacity(0.045)
    static let fillRaised = Color.white.opacity(0.075)
    static let fillHover = Color.white.opacity(0.105)
}

private enum CoveOnboardingMetrics {
    static let windowRadius: CGFloat = CoveRadius.window
    static let screenFill: CGFloat = 0.84
    static let screenMargin: CGFloat = 18
    static let minSize = CGSize(width: 960, height: 640)
    static let maxSize = CGSize(width: 1140, height: 740)
    static let gutter: CGFloat = 36
    static let railWidth: CGFloat = 340
    static let columnGap: CGFloat = 30
    static let headerHeight: CGFloat = 44
    static let footerHeight: CGFloat = 44
}

private enum CoveOnboardingType {
    static let display: CGFloat = 31
    static let displayTracking: CGFloat = -0.7
    static let title: CGFloat = 26
    static let lede: CGFloat = 14.5
    static let sectionLabel: CGFloat = 10.5
    static let sectionTracking: CGFloat = 0.7
    static let body: CGFloat = 13
    static let caption: CGFloat = 12
    static let keycap: CGFloat = 10
}

@MainActor
private enum CoveOnboardingIconCache {
    static let appIcon: NSImage = NSApp.applicationIconImage
}

// MARK: - Bulletproof Borderless Window Dragging (Welcome + All Steps)

/// Visual effect backdrop that explicitly permits dragging a borderless NSWindow.
private final class CoveDraggableVisualEffectView: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// NSHostingView subclass that allows AppKit background window dragging on borderless windows.
private final class CoveDraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// Transparent background drag handle view calling `window?.performDrag(with:)` directly so
/// dragging ANY non-interactive surface (Welcome aurora, header bar, margins) moves the window
/// smoothly at 120fps on macOS 13–26 without stealing clicks from SwiftUI controls above it.
private final class CoveWindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let win = self.window {
            win.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}

private struct CoveWindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> CoveWindowDragNSView {
        let view = CoveWindowDragNSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        return view
    }

    func updateNSView(_ nsView: CoveWindowDragNSView, context: Context) {}
}

private struct CoveVibrancyBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = CoveDraggableVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blending { nsView.blendingMode = blending }
        if nsView.state != .active { nsView.state = .active }
    }
}

/// Exact Snapzy `LiquidGlassWindowBackdrop`: live HUD vibrancy + directional dark scrim +
/// top-leading radial bloom + 1pt top specular hairline + outer hairline border.
private struct CoveGlassWindowBackdrop: View {
    var cornerRadius: CGFloat = CoveOnboardingMetrics.windowRadius
    var bloomRadius: CGFloat = 620

    var body: some View {
        ZStack {
            CoveVibrancyBackdrop(material: .hudWindow, blending: .behindWindow)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.46),
                    Color.black.opacity(0.38),
                    Color.black.opacity(0.44),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [Color.white.opacity(0.06), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: bloomRadius
            )
        }
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.white.opacity(0.02), .white.opacity(0.34), .white.opacity(0.02)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Cove Pure 2-Color Black & White Welcome Palette

private struct CoveWelcomeRGB {
    var r: Double
    var g: Double
    var b: Double

    var color: Color { Color(red: r, green: g, blue: b) }

    static func mix(_ a: CoveWelcomeRGB, _ b: CoveWelcomeRGB, _ t: Double) -> CoveWelcomeRGB {
        CoveWelcomeRGB(
            r: a.r + (b.r - a.r) * t,
            g: a.g + (b.g - a.g) * t,
            b: a.b + (b.b - a.b) * t
        )
    }
}

private enum CoveWelcomePalette {
    static let pureBlack       = CoveWelcomeRGB(r: 0.040, g: 0.040, b: 0.040)
    static let obsidianBase    = CoveWelcomeRGB(r: 0.095, g: 0.095, b: 0.095)
    static let charcoalMid     = CoveWelcomeRGB(r: 0.180, g: 0.180, b: 0.180)
    static let silverMist      = CoveWelcomeRGB(r: 0.440, g: 0.440, b: 0.440)
    static let frostSilver     = CoveWelcomeRGB(r: 0.800, g: 0.800, b: 0.800)
    static let pureWhite       = CoveWelcomeRGB(r: 1.000, g: 1.000, b: 1.000)

    static let voidDark        = Color(white: 0.04)
    static let obsidianShadow  = Color(white: 0.02)
    static let buttonHoverFill = Color(white: 0.16)
    static let buttonPressFill = Color(white: 0.10)
}

// MARK: - Brand Icon Coordinate Preference Key

private enum CoveOnboardingRootSpace {
    static let name = "cove.onboarding.root"
}

private struct CoveBrandIconFrameKey: PreferenceKey {
    static var defaultValue: CGRect { .zero }
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}

// MARK: - Snapzy 1:1 Welcome Onboarding (Arc/Snapzy Fluid Aurora + Film Grain + Focus-Pull + Logo Dock)

private struct CoveOnboardingWelcome: View {
    var externalStartTrigger: Int = 0
    var instantReveal: Bool = false
    var targetLogoFrame: CGRect = CGRect(
        x: CoveOnboardingMetrics.gutter,
        y: (CoveOnboardingMetrics.gutter - 10) + (CoveOnboardingMetrics.headerHeight - 26) * 0.5,
        width: 26,
        height: 26
    )
    var onReadyForPrewarm: () -> Void = {}
    var onBeginTransition: () -> Void
    var onDockLogo: () -> Void = {}
    var onCompleteTransition: () -> Void
    var onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var envReduceMotion

    @State private var hasStarted = false
    @State private var portalProgress: CGFloat = 0
    @State private var isFlooded = false
    @State private var markIn = false
    @State private var markBreathing = false
    @State private var markElevation: CGFloat = 0
    @State private var revealedWordCount = 0
    @State private var periodRevealed = false
    @State private var subtitleIn = false
    @State private var ctaIn = false
    @State private var isExiting = false
    @State private var auroraExitProgress: CGFloat = 0
    @State private var logoMorphProgress: CGFloat = 0
    @State private var dockRingProgress: CGFloat = 0
    @State private var reduceMotionOpacity: Double = 1.0

    private var reduceMotion: Bool { envReduceMotion }

    private func phaseAnimation(_ base: Animation) -> Animation? {
        reduceMotion ? nil : base
    }

    private let headlineWords = ["Meet", "Cove"]
    private let headlinePunctuation = "."

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                if !isFlooded {
                    CoveWelcomePalette.voidDark
                        .frame(width: size.width, height: size.height)
                        .clipShape(CoveRadius.rect(CoveOnboardingMetrics.windowRadius))
                        .allowsHitTesting(false)
                }

                if !isFlooded {
                    CoveWelcomeOrbAmbientAura(progress: portalProgress, drifts: !reduceMotion)
                        .position(x: size.width * 0.5, y: size.height * 0.5)
                        .allowsHitTesting(false)
                }

                dissolvingAuroraSurface(in: size)
                    .allowsHitTesting(false)

                // Full-window drag surface behind the CTA and close button so dragging anywhere
                // on the Welcome aurora smoothly moves the borderless window.
                if !isExiting {
                    CoveWindowDragHandle()
                        .frame(width: size.width, height: size.height)
                }

                if !reduceMotion && dockRingProgress > 0.001 {
                    dockArrivalRing
                        .position(x: targetLogoFrame.midX, y: targetLogoFrame.midY)
                        .allowsHitTesting(false)
                }

                welcomeContent
                    .opacity(isExiting ? 0 : 1)
                    .blur(radius: isExiting && !reduceMotion ? 10 : 0)
                    .scaleEffect(isExiting && !reduceMotion ? 0.94 : 1.0)
                    .offset(y: isExiting && !reduceMotion ? -14 : 0)
                    .animation(
                        phaseAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.28)),
                        value: isExiting
                    )
                    .frame(width: size.width, height: size.height)

                heroMark(in: size)

                closeButton
                    .frame(width: size.width, height: size.height)
                    .opacity(isExiting ? 0 : 1)
                    .animation(phaseAnimation(.easeOut(duration: 0.18)), value: isExiting)
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(!isExiting)
        .task {
            await playTimeline()
        }
        .onChange(of: externalStartTrigger) { _, _ in
            triggerStart(allowEarly: true)
        }
        .onChange(of: instantReveal) { _, nowInstant in
            if nowInstant {
                portalProgress = 1.0
                isFlooded = true
                markIn = true
                markElevation = 1.0
                revealedWordCount = headlineWords.count
                periodRevealed = true
                subtitleIn = true
                ctaIn = true
                onReadyForPrewarm()
            }
        }
    }

    private func dissolvingAuroraSurface(in windowSize: CGSize) -> some View {
        let shouldDrift = !reduceMotion && !isExiting
        let windowShape = CoveRadius.rect(CoveOnboardingMetrics.windowRadius)
        let exitT = reduceMotion ? 0 : max(0, min(1, auroraExitProgress))
        let exitOpacity = reduceMotion ? reduceMotionOpacity : Double(1.0 - exitT)

        return ZStack {
            CoveWelcomeAuroraBackdrop(drifts: shouldDrift)
            CoveWelcomeFilmGrainOverlay()
                .allowsHitTesting(false)

            if !isFlooded {
                CoveWelcomeOrbSwirlCore(progress: portalProgress, drifts: shouldDrift)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: windowSize.width, height: windowSize.height)
        .drawingGroup(opaque: isFlooded)
        .modifier(CoveWelcomeLiquidPortalModifier(
            progress: portalProgress,
            isFullyOpen: isFlooded,
            drifts: shouldDrift
        ))
        .scaleEffect(1.0 + 0.055 * exitT)
        .clipShape(windowShape)
        .overlay {
            windowShape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isFlooded ? 0.30 : 0.14),
                        Color.white.opacity(isFlooded ? 0.08 : 0.05),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
        }
        .opacity(exitOpacity)
    }

    private func heroMark(in windowSize: CGSize) -> some View {
        CoveBrandMarkView()
            .foregroundStyle(Color.white)
            .modifier(
                CoveWelcomeHeroMarkFlightModifier(
                    elevation: markElevation,
                    dockProgress: logoMorphProgress,
                    markIn: markIn,
                    markBreathing: markBreathing && !isExiting,
                    windowSize: windowSize,
                    targetLogoFrame: targetLogoFrame,
                    reduceMotion: reduceMotion
                )
            )
            .opacity(reduceMotionOpacity)
            .allowsHitTesting(false)
    }

    private var dockArrivalRing: some View {
        let clamped = max(0, min(1, dockRingProgress))
        let diameter = 18 + 26 * clamped
        let opacity = 0.62 * Double(pow(1.0 - clamped, 1.5))
        return Circle()
            .strokeBorder(
                Color.white.opacity(opacity),
                lineWidth: 1.0
            )
            .frame(width: diameter, height: diameter)
    }

    private var welcomeContent: some View {
        VStack(spacing: 0) {
            Spacer()
                .frame(height: 76)

            CoveWelcomeFocusWaveHeadline(
                words: headlineWords,
                trailingPunctuation: headlinePunctuation,
                revealedWordCount: revealedWordCount,
                periodRevealed: periodRevealed,
                reduceMotion: reduceMotion
            )
            .allowsHitTesting(false)

            Text("A native macOS Liquid Glass Dock built for fluid motion, instant media control, and calm focus.")
                .font(.system(size: 16.5, weight: .medium))
                .tracking(-0.15)
                .foregroundStyle(Color.white.opacity(0.90))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .shadow(color: CoveWelcomePalette.obsidianShadow.opacity(0.45), radius: 14, y: 3)
                .padding(.top, 14)
                .opacity(subtitleIn ? 1 : 0)
                .blur(radius: reduceMotion ? 0 : (subtitleIn ? 0 : 12))
                .offset(y: reduceMotion ? 0 : (subtitleIn ? 0 : 7))
                .animation(phaseAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.72)), value: subtitleIn)
                .allowsHitTesting(false)

            CoveWelcomeArrowButton(
                isRevealed: ctaIn,
                reduceMotion: reduceMotion,
                action: { triggerStart(allowEarly: false) }
            )
            .padding(.top, 30)
        }
        .padding(.horizontal, CoveOnboardingMetrics.gutter)
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Spacer()
                CoveWelcomeCloseButton(flooded: isFlooded, reduceMotion: reduceMotion, action: onClose)
            }
            Spacer()
        }
        .padding(.trailing, CoveOnboardingMetrics.gutter - 10)
        .padding(.top, CoveOnboardingMetrics.gutter - 10)
    }

    @MainActor
    private func playTimeline() async {
        guard !hasStarted else { return }
        hasStarted = true

        let tokenCount = headlineWords.count

        if reduceMotion || instantReveal {
            portalProgress = 1.0
            isFlooded = true
            markIn = true
            markElevation = 1.0
            revealedWordCount = tokenCount
            periodRevealed = true
            subtitleIn = true
            ctaIn = true
            onReadyForPrewarm()
            return
        }

        // Beat 1: Organic liquid-aurora orb blooms smoothly out of midnight-cobalt void
        withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: 1.05)) {
            portalProgress = 0.27
        }
        guard await sleepSeconds(1.10) else { return }

        // Beat 2: Seamless liquid surge edge-to-edge across the entire window
        withAnimation(.timingCurve(0.32, 0.04, 0.16, 1.0, duration: 1.15)) {
            portalProgress = 1.0
        }

        // Beat 3: Solo white Cove mark pulls out of optical cinema blur at center
        guard await sleepSeconds(0.68) else { return }
        markIn = true

        guard await sleepSeconds(0.42) else { return }
        isFlooded = true
        markBreathing = true

        // Beat 4: Mark glides smoothly up to hero perch above "Meet Cove."
        guard await sleepSeconds(0.75) else { return }
        withAnimation(.timingCurve(0.22, 0.0, 0.12, 1.0, duration: 0.82)) {
            markElevation = 1.0
        }

        // Beat 5: Arc word-by-word optical focus-pull headline
        guard await sleepSeconds(0.20) else { return }
        for idx in 1...max(tokenCount, 1) {
            revealedWordCount = idx
            if idx < tokenCount {
                guard await sleepSeconds(0.14) else { return }
            }
        }
        guard await sleepSeconds(0.16) else { return }
        periodRevealed = true

        // Beat 6: Subtitle settles into focus
        guard await sleepSeconds(0.18) else { return }
        subtitleIn = true

        // Beat 7: Editorial white capsule arrow button appears + silently pre-warm Step 1
        guard await sleepSeconds(0.24) else { return }
        ctaIn = true
        onReadyForPrewarm()
    }

    private func sleepSeconds(_ seconds: Double) async -> Bool {
        do {
            try await Task.sleep(for: .seconds(seconds))
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    private func triggerStart(allowEarly: Bool = false) {
        guard (ctaIn || allowEarly), !isExiting else { return }
        isExiting = true
        portalProgress = 1.0
        isFlooded = true
        markIn = true
        markElevation = 1.0

        if reduceMotion {
            onReadyForPrewarm()
            onBeginTransition()
            onDockLogo()
            withAnimation(.easeOut(duration: 0.24)) {
                reduceMotionOpacity = 0.0
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                onCompleteTransition()
            }
            return
        }

        onReadyForPrewarm()

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(25))
            withAnimation(.timingCurve(0.22, 0.0, 0.16, 1.0, duration: 0.56)) {
                auroraExitProgress = 1.0
            }
            withAnimation(.timingCurve(0.22, 0.0, 0.10, 1.0, duration: 0.90)) {
                logoMorphProgress = 1.0
            }

            try? await Task.sleep(for: .milliseconds(70))
            onBeginTransition()

            try? await Task.sleep(for: .milliseconds(835))
            onDockLogo()
            withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.38)) {
                dockRingProgress = 1.0
            }

            try? await Task.sleep(for: .milliseconds(400))
            onCompleteTransition()
        }
    }
}

// MARK: - Hero Mark Flight Modifier (Center → Perch → Crystallized App Icon → 26×26 Header Dock)

private struct CoveWelcomeHeroMarkFlightModifier: ViewModifier, Animatable {
    var elevation: CGFloat
    var dockProgress: CGFloat
    let markIn: Bool
    let markBreathing: Bool
    let windowSize: CGSize
    let targetLogoFrame: CGRect
    let reduceMotion: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(elevation, dockProgress) }
        set {
            elevation = newValue.first
            dockProgress = newValue.second
        }
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    func body(content: Content) -> some View {
        let e = max(0, min(1, elevation))
        let d = reduceMotion ? 0 : max(0, min(1, dockProgress))

        let centerX = windowSize.width * 0.5
        let centerY = windowSize.height * 0.5
        let heroY = centerY - 94
        let perchY = centerY + (heroY - centerY) * e
        let perchSize: CGFloat = 84 + (56 - 84) * e

        let targetW = max(16, targetLogoFrame.width)
        let targetX = targetLogoFrame.midX
        let targetY = targetLogoFrame.midY
        let arcSine = sin(d * .pi)
        let currentX = centerX + (targetX - centerX) * d - 20 * arcSine
        let currentY = perchY + (targetY - perchY) * d - 28 * arcSine

        let iconCrystallize = Double(Self.smoothstep(0.02, 0.28, d))
        let markCrossfadeOut = Double(Self.smoothstep(0.14, 0.34, d))
        let markOpacity = 1.0 - markCrossfadeOut

        let startIconSize: CGFloat = 62
        let currentIconSize = startIconSize + (targetW - startIconSize) * d
        let currentIconRadius = CoveRadius.card + (CoveRadius.controlS - CoveRadius.card) * d
        let iconShape = RoundedRectangle(cornerRadius: currentIconRadius, style: .continuous)

        let insideIconMarkSize = currentIconSize * 0.58
        let settleBlend = Self.smoothstep(0.0, 0.30, d)
        let currentMarkSize = perchSize + (insideIconMarkSize - perchSize) * settleBlend

        let elevationBlur = reduceMotion ? 0 : sin(e * .pi) * 6.0
        let flightBlur = reduceMotion ? 0 : arcSine * 1.8
        let revealBlur: CGFloat = reduceMotion ? 0 : (markIn ? 0 : 28)
        let motionBlur = d > 0.001 ? flightBlur : elevationBlur
        let breatheScale: CGFloat = reduceMotion ? 1.0 : (markBreathing ? 1.03 : (markIn ? 1.0 : 0.80))

        ZStack {
            if iconCrystallize > 0.004 {
                Image(nsImage: CoveOnboardingIconCache.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: currentIconSize, height: currentIconSize)
                    .clipShape(iconShape)
                    .overlay {
                        iconShape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.32 * Double(arcSine)),
                                    Color.white.opacity(0.06 * Double(arcSine)),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.6
                        )
                        .allowsHitTesting(false)
                    }
                    .shadow(color: Color.black.opacity(0.36 * Double(arcSine)), radius: 16, x: 0, y: 7)
                    .scaleEffect(0.88 + 0.12 * CGFloat(iconCrystallize))
                    .opacity(iconCrystallize)
            }

            if markOpacity > 0.004 {
                content
                    .frame(width: currentMarkSize, height: currentMarkSize)
                    .shadow(color: CoveWelcomePalette.obsidianShadow.opacity(0.42 * markOpacity), radius: 16, y: 6)
                    .shadow(color: Color.white.opacity(0.24 * markOpacity), radius: 8, y: 0)
                    .blur(radius: revealBlur)
                    .scaleEffect(breatheScale)
                    .opacity(markIn ? markOpacity : 0)
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.92), value: markIn)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.50), value: markBreathing)
            }
        }
        .blur(radius: motionBlur)
        .position(x: currentX, y: currentY)
    }
}

// MARK: - Organic Liquid Portal, Swirl Core, 5×5 Fold-Free Aurora & 35mm Grain

private struct CoveWelcomeLiquidPortalModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let isFullyOpen: Bool
    let drifts: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        if isFullyOpen || progress >= 0.999 {
            content
        } else {
            let clamped = max(0, min(1, progress))
            let organicAmount = max(0, 1 - max(0, (clamped - 0.27) / 0.45))
            let featherBlur = 20 * organicAmount

            content.mask {
                Group {
                    if drifts {
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                            portalCanvas(at: context.date.timeIntervalSinceReferenceDate)
                        }
                    } else {
                        portalCanvas(at: 0)
                    }
                }
                .blur(radius: featherBlur)
            }
        }
    }

    private func portalCanvas(at time: TimeInterval) -> some View {
        Canvas { context, size in
            let clamped = max(0, min(1, progress))
            guard clamped > 0.001 else { return }

            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let maxDiagonal = hypot(size.width, size.height) * 0.65

            let organicAmount = max(0, 1 - max(0, (clamped - 0.27) / 0.48))
            let breathe: CGFloat = drifts ? (1.0 + CGFloat(sin(time * 2.35)) * 0.042 * organicAmount) : 1.0
            let orbRadius: CGFloat = 154 * breathe
            let radius: CGFloat
            if clamped <= 0.27 {
                radius = orbRadius * (clamped / 0.27)
            } else {
                let floodT = (clamped - 0.27) / 0.73
                let eased = floodT * floodT * (3 - 2 * floodT)
                radius = orbRadius + (maxDiagonal * 1.45 - orbRadius) * eased
            }

            let path = Self.organicBlobPath(
                center: center,
                radius: radius,
                organicAmount: organicAmount,
                time: drifts ? time : 0.8
            )
            context.fill(path, with: .color(.white))

            if clamped > 0.72 {
                let sealOpacity = Double((clamped - 0.72) / 0.28)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(sealOpacity)))
            }
        }
    }

    static func organicBlobPath(
        center: CGPoint,
        radius: CGFloat,
        organicAmount: CGFloat,
        time: TimeInterval
    ) -> Path {
        let steps = 36
        let t = Double(time)
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps)

        for i in 0..<steps {
            let theta = (Double(i) / Double(steps)) * (.pi * 2.0)
            let wave =
                0.155 * sin(3.0 * theta + t * 1.55)
                + 0.110 * cos(2.0 * theta - t * 1.15 + 0.8)
                + 0.065 * sin(4.0 * theta + t * 2.05 + 1.7)
                + 0.035 * cos(5.0 * theta - t * 1.75 + 2.6)
            let r = radius * (1.0 + CGFloat(wave) * organicAmount)
            pts.append(CGPoint(
                x: center.x + CGFloat(cos(theta)) * r,
                y: center.y + CGFloat(sin(theta)) * r
            ))
        }

        var path = Path()
        guard let last = pts.last, let first = pts.first else { return path }
        path.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
        for i in 0..<steps {
            let cur = pts[i]
            let next = pts[(i + 1) % steps]
            path.addQuadCurve(to: CGPoint(x: (cur.x + next.x) * 0.5, y: (cur.y + next.y) * 0.5), control: cur)
        }
        path.closeSubpath()
        return path
    }
}

private struct CoveWelcomeOrbAmbientAura: View, Animatable {
    var progress: CGFloat
    let drifts: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let clamped = max(0, min(1, progress))
        let fadeIn = min(1.0, clamped / 0.22)
        let fadeOut = 1.0 - max(0, min(1, (clamped - 0.32) / 0.42))
        let opacity = Double(fadeIn * fadeOut)

        Group {
            if drifts {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    corona(at: context.date.timeIntervalSinceReferenceDate, clamped: clamped, opacity: opacity)
                }
            } else {
                corona(at: 0.8, clamped: clamped, opacity: opacity)
            }
        }
    }

    private func corona(at time: TimeInterval, clamped: CGFloat, opacity: Double) -> some View {
        let breathe = 1.0 + sin(time * 2.1) * 0.055
        let orbit1X = cos(time * 1.15) * 48
        let orbit1Y = sin(time * 0.95) * 40
        let orbit2X = cos(-time * 0.90 + 2.2) * 54
        let orbit2Y = sin(-time * 1.10 + 1.4) * 44

        return ZStack {
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.28 * opacity), location: 0.0),
                        .init(color: Color.white.opacity(0.10 * opacity), location: 0.48),
                        .init(color: .clear, location: 1.0),
                    ],
                    center: .center, startRadius: 0, endRadius: 320
                ))
                .frame(width: 640, height: 640)
                .scaleEffect(breathe)

            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.24 * opacity), location: 0.0),
                        .init(color: Color.white.opacity(0.08 * opacity), location: 0.52),
                        .init(color: .clear, location: 1.0),
                    ],
                    center: .center, startRadius: 0, endRadius: 210
                ))
                .frame(width: 420, height: 420)
                .offset(x: orbit1X, y: orbit1Y)

            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.16 * opacity), location: 0.0),
                        .init(color: Color.white.opacity(0.05 * opacity), location: 0.55),
                        .init(color: .clear, location: 1.0),
                    ],
                    center: .center, startRadius: 0, endRadius: 220
                ))
                .frame(width: 440, height: 440)
                .offset(x: orbit2X, y: orbit2Y)
        }
        .scaleEffect(0.86 + clamped * 1.25)
    }
}

private struct CoveWelcomeOrbSwirlCore: View, Animatable {
    var progress: CGFloat
    let drifts: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let clamped = max(0, min(1, progress))
        let dissolve = 1.0 - max(0, min(1, (clamped - 0.26) / 0.22))
        let expansionScale = 1.0 + max(0, clamped - 0.27) * 1.85

        Group {
            if drifts {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    livingFluidCore(at: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                livingFluidCore(at: 0.8)
            }
        }
        .frame(width: 460, height: 460)
        .mask {
            Circle().fill(RadialGradient(
                stops: [
                    .init(color: .white, location: 0.0),
                    .init(color: .white.opacity(0.92), location: 0.50),
                    .init(color: .clear, location: 1.0),
                ],
                center: .center, startRadius: 0, endRadius: 230
            ))
        }
        .scaleEffect(expansionScale)
        .opacity(Double(dissolve * dissolve))
    }

    private func livingFluidCore(at time: TimeInterval) -> some View {
        ZStack {
            swirlField(at: time)
            causticRibbons(at: time)
                .blur(radius: 14)
                .blendMode(.screen)
                .opacity(0.82)
        }
    }

    @ViewBuilder
    private func swirlField(at time: TimeInterval) -> some View {
#if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            let t = Float(time)
            let p11x = 0.333 + sin(t * 1.35) * 0.052
            let p11y = 0.333 + cos(t * 1.18 + 0.5) * 0.052
            let p12x = 0.667 + cos(t * 1.28 + 1.4) * 0.052
            let p12y = 0.333 + sin(t * 1.42 + 0.9) * 0.052
            let p21x = 0.333 + cos(t * 1.15 + 2.3) * 0.052
            let p21y = 0.667 + sin(t * 1.30 + 1.8) * 0.052
            let p22x = 0.667 + sin(t * 1.24 + 3.1) * 0.052
            let p22y = 0.667 + cos(t * 1.38 + 2.5) * 0.052

            let white = CoveWelcomePalette.pureWhite.color
            let frost = CoveWelcomePalette.frostSilver.color
            let silver = CoveWelcomePalette.silverMist.color
            let charcoal = CoveWelcomePalette.charcoalMid.color
            let obsidian = CoveWelcomePalette.obsidianBase.color

            MeshGradient(
                width: 4,
                height: 4,
                points: [
                    [0.0, 0.0], [0.333, 0.0], [0.667, 0.0], [1.0, 0.0],
                    [0.0, 0.333], [p11x, p11y], [p12x, p12y], [1.0, 0.333],
                    [0.0, 0.667], [p21x, p21y], [p22x, p22y], [1.0, 0.667],
                    [0.0, 1.0], [0.333, 1.0], [0.667, 1.0], [1.0, 1.0],
                ],
                colors: [
                    white, frost, silver, obsidian,
                    charcoal, white, frost, silver,
                    obsidian, silver, white, charcoal,
                    obsidian, charcoal, frost, white,
                ],
                smoothsColors: true
            )
            .rotationEffect(.degrees(time * 34))
        } else {
            classicSwirlField(at: time)
        }
#else
        classicSwirlField(at: time)
#endif
    }

    private func classicSwirlField(at time: TimeInterval) -> some View {
        AngularGradient(
            colors: [
                CoveWelcomePalette.pureBlack.color,
                CoveWelcomePalette.silverMist.color,
                CoveWelcomePalette.pureWhite.color,
                CoveWelcomePalette.charcoalMid.color,
                CoveWelcomePalette.pureBlack.color,
            ],
            center: .center,
            angle: .degrees(time * 34)
        )
        .blur(radius: 28)
    }

    private func causticRibbons(at time: TimeInterval) -> some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let r = min(size.width, size.height) * 0.28

            let a1 = time * 1.45
            var p1 = Path()
            p1.move(to: CGPoint(x: cx + cos(a1) * r * 1.15, y: cy + sin(a1) * r * 1.15))
            p1.addCurve(
                to: CGPoint(x: cx + cos(a1 + .pi * 0.92) * r * 1.10, y: cy + sin(a1 + .pi * 0.92) * r * 1.10),
                control1: CGPoint(x: cx + cos(a1 + 0.9) * r * 0.75, y: cy + sin(a1 + 0.9) * r * 0.75),
                control2: CGPoint(x: cx + cos(a1 - 0.8) * r * 0.68, y: cy + sin(a1 - 0.8) * r * 0.68)
            )
            context.stroke(p1, with: .color(Color.white.opacity(0.68)), style: StrokeStyle(lineWidth: 26, lineCap: .round))

            let a2 = -time * 1.15 + 1.9
            var p2 = Path()
            p2.move(to: CGPoint(x: cx + cos(a2) * r * 1.05, y: cy + sin(a2) * r * 1.05))
            p2.addCurve(
                to: CGPoint(x: cx + cos(a2 + .pi * 1.05) * r * 1.00, y: cy + sin(a2 + .pi * 1.05) * r * 1.00),
                control1: CGPoint(x: cx + cos(a2 - 1.1) * r * 0.82, y: cy + sin(a2 - 1.1) * r * 0.82),
                control2: CGPoint(x: cx + cos(a2 + 1.2) * r * 0.64, y: cy + sin(a2 + 1.2) * r * 0.64)
            )
            context.stroke(p2, with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: 22, lineCap: .round))

            let a3 = time * 1.85 + 3.4
            let highlightCenter = CGPoint(x: cx + cos(a3) * r * 0.56, y: cy + sin(a3) * r * 0.56)
            context.fill(
                Path(ellipseIn: CGRect(x: highlightCenter.x - 42, y: highlightCenter.y - 30, width: 84, height: 60)),
                with: .color(Color.white.opacity(0.55))
            )
        }
    }
}

private final class CoveWelcomeAuroraClock {
    var lastTime: TimeInterval = 2.1
}

private struct CoveWelcomeAuroraBackdrop: View {
    var drifts: Bool
    var body: some View {
#if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            CoveWelcomeMesh5x5Backdrop(drifts: drifts)
        } else {
            classicBackdrop
        }
#else
        classicBackdrop
#endif
    }

    private var classicBackdrop: some View {
        LinearGradient(
            colors: [
                Color(white: 0.96),
                Color(white: 0.54),
                Color(white: 0.14),
                Color(white: 0.05),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

#if compiler(>=6.0)
@available(macOS 15.0, *)
private struct CoveWelcomeMesh5x5Backdrop: View {
    var drifts: Bool
    @State private var clock = CoveWelcomeAuroraClock()

    // Pure 2-color Black & White monochrome silk gradient:
    // luminous white skylight across the top melting smoothly into velvety obsidian black
    // across the center and bottom so white typography & mark pop with editorial contrast.
    private static let toneRamp: [CoveWelcomeRGB] = [
        CoveWelcomePalette.pureWhite,
        CoveWelcomePalette.frostSilver,
        CoveWelcomePalette.silverMist,
        CoveWelcomePalette.charcoalMid,
        CoveWelcomePalette.obsidianBase,
        CoveWelcomePalette.pureBlack,
    ]

    private static let bases: [SIMD2<Float>] = {
        var grid: [SIMD2<Float>] = []
        grid.reserveCapacity(25)
        for row in 0..<5 {
            for col in 0..<5 {
                grid.append(SIMD2<Float>(Float(col) * 0.25, Float(row) * 0.25))
            }
        }
        return grid
    }()

    static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        let t = Float(time)
        var result: [SIMD2<Float>] = []
        result.reserveCapacity(25)
        for row in 0..<5 {
            for col in 0..<5 {
                let base = bases[row * 5 + col]
                let isLR = (col == 0 || col == 4)
                let isTB = (row == 0 || row == 4)
                let phase = Float(row * 5 + col) * 0.73
                let dx: Float = isLR ? 0 : sin(t * 0.85 + phase) * 0.032
                let dy: Float = isTB ? 0 : cos(t * 0.74 + phase * 1.29) * 0.032
                result.append([base.x + dx, base.y + dy])
            }
        }
        return result
    }

    static func colors(at time: TimeInterval, points: [SIMD2<Float>]) -> [Color] {
        let t = time
        let cos1 = cos(t * 0.45), sin1 = sin(t * 0.45)
        let cos2 = cos(-t * 0.33 + 1.3), sin2 = sin(-t * 0.33 + 1.3)

        var result: [Color] = []
        result.reserveCapacity(points.count)
        for pt in points {
            let x = Double(pt.x)
            let y = Double(pt.y)
            let dx = x - 0.5
            let dy = y - 0.5

            // Crisp radiant white at top melting into deep pure black across the focal center & base
            let baseY = pow(max(0.0, min(1.0, y)), 0.72)
            let wave1 = sin((dx * cos1 + dy * sin1) * 2.4 + t * 0.80)
            let wave2 = cos((dx * cos2 + dy * sin2) * 1.9 - t * 0.62 + 0.6)
            let centerDarken = exp(-((dx / 0.46) * (dx / 0.46) + ((y - 0.56) / 0.30) * ((y - 0.56) / 0.30))) * 0.28
            let radialEdge = (dx * dx) * 0.32
            let tone = max(0.0, min(1.0, baseY * 0.94 + radialEdge + centerDarken + 0.05 * wave1 + 0.03 * wave2))

            result.append(sampleTone(at: tone).color)
        }
        return result
    }

    private static func sampleTone(at t: Double) -> CoveWelcomeRGB {
        let clamped = max(0.0, min(1.0, t))
        let scaled = clamped * Double(toneRamp.count - 1)
        let index = min(Int(scaled), toneRamp.count - 2)
        let frac = scaled - Double(index)
        return CoveWelcomeRGB.mix(toneRamp[index], toneRamp[index + 1], frac)
    }

    var body: some View {
        if drifts {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let _ = (clock.lastTime = t)
                mesh(at: t)
            }
        } else {
            mesh(at: clock.lastTime)
        }
    }

    private func mesh(at time: TimeInterval) -> some View {
        let livePoints = Self.points(at: time)
        return MeshGradient(
            width: 5,
            height: 5,
            points: livePoints,
            colors: Self.colors(at: time, points: livePoints),
            smoothsColors: true
        )
    }
}
#endif

private struct CoveWelcomeFilmGrainOverlay: View {
    private static let tileImage: CGImage? = makeGrainTile(size: 512)

    var body: some View {
        if let cgImage = Self.tileImage {
            Image(decorative: cgImage, scale: 1.4)
                .resizable(resizingMode: .tile)
                .blendMode(.overlay)
                .opacity(0.14)
        }
    }

    private static func makeGrainTile(size: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 128, count: size * size)
        var state: UInt64 = 0x5A92_C0B4_17E3_9D11

        @inline(__always)
        func nextByte() -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return Int(z & 0xFF)
        }

        for i in 0..<pixels.count {
            let sum = nextByte() + nextByte()
            let centered = (sum - 255) * 124 / 255
            pixels[i] = UInt8(clamping: 128 + centered)
        }

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

// MARK: - Word-by-Word Optical Focus-Pull Headline & Editorial Arrow Pill

private struct CoveWelcomeFocusWaveHeadline: View {
    let words: [String]
    let trailingPunctuation: String?
    let revealedWordCount: Int
    let periodRevealed: Bool
    let reduceMotion: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                let isShown = index < revealedWordCount
                if index > 0 {
                    Spacer().frame(width: 15)
                }
                Text(word)
                    .font(.system(size: 60, weight: .bold))
                    .tracking(-1.4)
                    .foregroundStyle(Color.white)
                    .opacity(isShown ? 1 : 0)
                    .blur(radius: reduceMotion ? 0 : (isShown ? 0 : 22))
                    .scaleEffect(reduceMotion ? 1.0 : (isShown ? 1.0 : 1.07))
                    .offset(y: reduceMotion ? 0 : (isShown ? 0 : 7))
                    .rotationEffect(.degrees(reduceMotion ? 0 : (isShown ? 0 : -1.5)))
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.78), value: isShown)
            }

            if let punctuation = trailingPunctuation {
                Text(punctuation)
                    .font(.system(size: 60, weight: .bold))
                    .tracking(-1.4)
                    .foregroundStyle(Color.white)
                    .opacity(periodRevealed ? 1 : 0)
                    .blur(radius: reduceMotion ? 0 : (periodRevealed ? 0 : 14))
                    .scaleEffect(reduceMotion ? 1.0 : (periodRevealed ? 1.0 : 1.42))
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.56), value: periodRevealed)
            }
        }
        .multilineTextAlignment(.center)
        .shadow(color: CoveWelcomePalette.obsidianShadow.opacity(0.42), radius: 22, y: 5)
        .shadow(color: CoveWelcomePalette.obsidianShadow.opacity(0.20), radius: 6, y: 1)
    }
}

private struct CoveWelcomeArrowButton: View {
    let isRevealed: Bool
    let reduceMotion: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Color.clear.frame(width: 66, height: 38)
        }
        .buttonStyle(CoveWelcomeArrowPillStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(Text("Continue"))
        .opacity(isRevealed ? 1 : 0)
        .blur(radius: reduceMotion ? 0 : (isRevealed ? 0 : 14))
        .scaleEffect(reduceMotion ? 1.0 : (isRevealed ? 1.0 : 0.88))
        .offset(y: reduceMotion ? 0 : (isRevealed ? 0 : 8))
        .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.70), value: isRevealed)
        .allowsHitTesting(isRevealed)
    }
}

private struct CoveWelcomeArrowPillStyle: ButtonStyle {
    let reduceMotion: Bool
    func makeBody(configuration: Configuration) -> some View {
        CoveWelcomeArrowPillSurface(configuration: configuration, reduceMotion: reduceMotion)
    }
}

private struct CoveWelcomeArrowPillSurface: View {
    let configuration: ButtonStyleConfiguration
    let reduceMotion: Bool

    @State private var isHovered = false
    @State private var didPushCursor = false
    private let shape = Capsule(style: .continuous)

    private var isPressed: Bool { configuration.isPressed }
    private var isActive: Bool { isHovered || isPressed }

    private var fillColor: Color {
        if isPressed { return CoveWelcomePalette.buttonPressFill }
        return isHovered ? CoveWelcomePalette.buttonHoverFill : Color.white
    }

    private var arrowColor: Color {
        isActive ? Color.white : CoveWelcomePalette.obsidianBase.color
    }

    var body: some View {
        ZStack {
            shape.fill(fillColor)
            Image(systemName: "arrow.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(arrowColor)
                .offset(x: reduceMotion ? 0 : (isPressed ? 4.0 : (isHovered ? 2.5 : 0)))
        }
        .frame(width: 66, height: 38)
        .overlay {
            shape.strokeBorder(isActive ? Color.white.opacity(0.14) : Color.black.opacity(0.06), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .shadow(
            color: CoveWelcomePalette.obsidianShadow.opacity(isPressed ? 0.32 : (isHovered ? 0.42 : 0.28)),
            radius: isPressed ? 5 : (isHovered ? 14 : 10),
            y: isPressed ? 2 : (isHovered ? 6 : 4)
        )
        .scaleEffect(reduceMotion ? 1.0 : (isPressed ? 0.955 : (isHovered ? 1.04 : 1.0)))
        .animation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 0.78), value: isHovered)
        .animation(reduceMotion ? .easeInOut(duration: 0.08) : .spring(response: 0.16, dampingFraction: 0.84), value: isPressed)
        .onHover { hovering in
            if hovering && !didPushCursor {
                NSCursor.pointingHand.push()
                didPushCursor = true
            } else if !hovering && didPushCursor {
                NSCursor.pop()
                didPushCursor = false
            }
            isHovered = hovering
        }
        .onDisappear {
            if didPushCursor {
                NSCursor.pop()
                didPushCursor = false
            }
        }
    }
}

private struct CoveWelcomeCloseButton: View {
    let flooded: Bool
    let reduceMotion: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var shape: RoundedRectangle { CoveRadius.controlRect(forHeight: 28) }

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? Color.white : Color.white.opacity(flooded ? 0.88 : 0.64))
                .frame(width: 28, height: 28)
                .background(
                    shape
                        .fill(
                            flooded
                                ? CoveWelcomePalette.obsidianShadow.opacity(isHovered ? 0.56 : 0.34)
                                : (isHovered ? CoveGlassInk.fillHover : CoveGlassInk.fillRaised)
                        )
                        .overlay(
                            shape.strokeBorder(
                                Color.white.opacity(isHovered ? 0.40 : (flooded ? 0.26 : 0.12)),
                                lineWidth: 0.5
                            )
                        )
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .scaleEffect(!reduceMotion && isHovered ? 1.06 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: flooded)
        .onHover { isHovered = $0 }
        .help("Close Onboarding")
    }
}

// MARK: - Snapzy 1:1 Keycap, Overline, Step Rail & Floating Action Bar

private struct CoveKeycapChip: View {
    var label: String
    var emphasis: Bool = false

    var body: some View {
        Text(label)
            .font(.system(size: CoveOnboardingType.keycap + 1, weight: .semibold, design: .rounded))
            .foregroundStyle(emphasis ? CoveGlassInk.primary : CoveGlassInk.muted)
            .padding(.horizontal, 5.5)
            .frame(minWidth: 19, minHeight: 19)
            .background {
                ZStack {
                    CoveRadius.rect(CoveRadius.ornament).fill(Color.black.opacity(0.24))
                    CoveRadius.rect(CoveRadius.ornament).fill(Color.white.opacity(emphasis ? 0.20 : 0.08))
                    CoveRadius.rect(CoveRadius.ornament).strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(emphasis ? 0.36 : 0.16), Color.white.opacity(emphasis ? 0.10 : 0.04)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            }
            .fixedSize()
    }
}

private struct CoveOnboardingOverline: View {
    var text: String
    var tint: Color = CoveGlassInk.muted

    init(_ text: String, tint: Color = CoveGlassInk.muted) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.system(size: CoveOnboardingType.sectionLabel, weight: .semibold))
            .tracking(CoveOnboardingType.sectionTracking)
            .foregroundStyle(tint)
    }
}

enum CoveOnboardingStep: Int, CaseIterable, Identifiable {
    case permissions = 0
    case experience = 1
    case launcher = 2
    case handoff = 3
    case ready = 4

    var id: Int { rawValue }
    var stepNumber: Int { rawValue + 1 }

    var shortTitle: String {
        switch self {
        case .permissions: return "Permissions"
        case .experience:  return "Experience"
        case .launcher:    return "Launcher"
        case .handoff:     return "Desktop"
        case .ready:       return "Ready"
        }
    }
}

@MainActor
final class CoveOnboardingModel: ObservableObject {
    weak var controller: DKDockBarController?

    @Published var isShowingWelcome: Bool = true
    @Published var isFlowMounted: Bool = false
    @Published var isFlowSettled: Bool = false
    @Published var isBrandIconDocked: Bool = false
    @Published var instantWelcomeReveal: Bool = false
    @Published var currentStep: CoveOnboardingStep = .permissions
    @Published var completedSteps: Set<CoveOnboardingStep> = []

    @Published var accessibilityGranted: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var fullDiskAccessGranted: Bool = false
    @Published var calendarGranted: Bool = false

    @Published var orientation: Int = 0
    @Published var tileSize: Double = 54
    @Published var magnification: Bool = true
    @Published var minimizeEffect: Int = 0
    @Published var showMiniPlayer: Bool = true
    @Published var showMessagesPill: Bool = true
    @Published var previewMessages: Bool = false
    @Published var useZAppsLauncher: Bool = true
    @Published var zappsTrackpadPinchEnabled: Bool = true

    private var pollTimer: Timer?

    init(controller: DKDockBarController?) {
        self.controller = controller
        syncFromController()
    }

    func startPollingPermissions() {
        refreshPermissions()
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
            }
        }
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func syncFromController() {
        if let p = controller?.model.preferences {
            orientation = Int(p.orientation.rawValue)
            tileSize = Double(p.tileSize)
            magnification = p.magnification
            minimizeEffect = Int(p.minimizeEffect.rawValue)
            showMiniPlayer = p.showMiniPlayer
            showMessagesPill = p.showMessagesPill
            useZAppsLauncher = p.useZAppsLauncher
            zappsTrackpadPinchEnabled = p.zappsTrackpadPinchEnabled
        }
        refreshPermissions()
    }

    func refreshPermissions() {
        accessibilityGranted = AXIsProcessTrusted()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        fullDiskAccessGranted = controller?.messagesMonitor.probeFullDiskAccess() ?? false
        calendarGranted = DKCalendarPeekController.hasCalendarAccess()
    }

    func applyLivePreferences() {
        guard let ctrl = controller else { return }
        let p = ctrl.model.preferences
        p.orientation = DKOrientation(rawValue: UInt32(orientation))
        p.tileSize = Float(tileSize.rounded())
        p.magnification = magnification
        p.minimizeEffect = DKMinimizeEffect(rawValue: UInt32(minimizeEffect))
        p.showMiniPlayer = showMiniPlayer
        p.showMessagesPill = showMessagesPill
        p.useZAppsLauncher = useZAppsLauncher
        p.zappsTrackpadPinchEnabled = zappsTrackpadPinchEnabled
        p.save()
        if useZAppsLauncher {
            ctrl.model.ensureAppsLauncherTileBesideFinder()
        }
        ctrl.actionsDidChangeDockPreferences(ctrl.actions)
        ctrl.relayoutImmediate()
    }

    func setPreviewMessages(_ enabled: Bool) {
        previewMessages = enabled
        guard let ctrl = controller else { return }
        if enabled {
            if !showMessagesPill {
                showMessagesPill = true
                applyLivePreferences()
            }
            ctrl.messagesMonitor.injectTest(DKMessagesMonitor.samplePreviewThreads())
        } else {
            ctrl.messagesMonitor.injectTest(nil)
        }
    }

    func advance() {
        completedSteps.insert(currentStep)
        if let next = CoveOnboardingStep(rawValue: currentStep.rawValue + 1) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                currentStep = next
            }
        }
    }

    func goBack() {
        if let prev = CoveOnboardingStep(rawValue: currentStep.rawValue - 1) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                currentStep = prev
            }
        }
    }

    func jump(to step: CoveOnboardingStep) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            currentStep = step
        }
    }

    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openFullDiskAccess() {
        _ = controller?.messagesMonitor.probeFullDiskAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }

    func requestCalendar() {
        DKCalendarPeekController.requestCalendarAccess { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
            }
        }
    }

    func openSystemDockSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct CoveStepRail: View {
    @ObservedObject var model: CoveOnboardingModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(CoveOnboardingStep.allCases.enumerated()), id: \.element) { idx, step in
                if idx > 0 {
                    track(leadingInto: step)
                }
                node(for: step)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.currentStep)
    }

    private func node(for step: CoveOnboardingStep) -> some View {
        let isCurrent = model.currentStep == step
        let isVisited = model.completedSteps.contains(step) || step.rawValue < model.currentStep.rawValue
        let isReachable = isVisited || step.stepNumber <= model.currentStep.stepNumber

        return Button {
            guard isReachable else { return }
            model.jump(to: step)
        } label: {
            HStack(spacing: CoveSpace.md) {
                ZStack {
                    Circle().fill(isCurrent ? Color.white : (isVisited ? Color.white.opacity(0.16) : Color.white.opacity(0.04)))
                    Circle().strokeBorder(isCurrent ? Color.clear : CoveGlassInk.faint.opacity(isVisited ? 0.85 : 0.45), lineWidth: 0.75)

                    if isVisited, !isCurrent {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(CoveGlassInk.primary)
                    } else {
                        Text("\(step.stepNumber)")
                            .font(.system(size: 10.5, weight: isCurrent ? .bold : .medium))
                            .foregroundStyle(isCurrent ? Color(red: 0.04, green: 0.08, blue: 0.22) : CoveGlassInk.muted)
                    }
                }
                .scaleEffect(isCurrent ? 1.04 : 1)
                .frame(width: 22, height: 22)

                Text(step.shortTitle)
                    .font(.system(size: CoveOnboardingType.caption, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? CoveGlassInk.primary : (isVisited ? CoveGlassInk.body : CoveGlassInk.muted))
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isReachable)
    }

    private func track(leadingInto step: CoveOnboardingStep) -> some View {
        let isTraversed = step.stepNumber <= model.currentStep.stepNumber
        return ZStack(alignment: .leading) {
            Capsule(style: .continuous).fill(CoveGlassInk.faint.opacity(0.32))
            Capsule(style: .continuous)
                .fill(CoveGlassInk.primary.opacity(0.82))
                .scaleEffect(x: isTraversed ? 1 : 0, anchor: .leading)
        }
        .frame(height: 1.5)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CoveSpace.md)
    }
}

private struct CoveFloatingActionBar: View {
    var skipTitle: String?
    var continueTitle: String
    var continueKey: String? = "\u{21A9}"
    var onSkip: (() -> Void)?
    var onContinue: () -> Void

    @State private var hoverSkip = false
    @State private var hoverContinue = false

    var body: some View {
        HStack(spacing: 0) {
            if let skipTitle, let onSkip {
                Button(action: onSkip) {
                    Text(skipTitle)
                        .font(.system(size: CoveOnboardingType.body + 1, weight: .medium))
                        .foregroundStyle(hoverSkip ? CoveGlassInk.primary : CoveGlassInk.body)
                        .padding(.horizontal, 14)
                        .frame(maxHeight: .infinity)
                        .background {
                            if hoverSkip {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                                    )
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hoverSkip = $0 }

                Rectangle()
                    .fill(LinearGradient(
                        colors: [.white.opacity(0.0), .white.opacity(0.18), .white.opacity(0.0)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: 0.5, height: 18)
                    .padding(.horizontal, 2)
            }

            Button(action: onContinue) {
                HStack(spacing: CoveSpace.sm) {
                    Text(continueTitle)
                        .font(.system(size: CoveOnboardingType.body + 1, weight: .medium))
                        .foregroundStyle(CoveGlassInk.primary)
                    if let continueKey {
                        CoveKeycapChip(label: continueKey, emphasis: true)
                    }
                }
                .padding(.horizontal, 15)
                .frame(maxHeight: .infinity)
                .background {
                    if hoverContinue {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.11))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [.white.opacity(0.24), .white.opacity(0.08)],
                                            startPoint: .top, endPoint: .bottom
                                        ),
                                        lineWidth: 0.5
                                    )
                            )
                    }
                }
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hoverContinue = $0 }
        }
        .padding(3.5)
        .frame(height: 40)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.52))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.20), .white.opacity(0.06)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                )
        }
        .clipShape(Capsule(style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
        .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
    }
}

// MARK: - Root Snapzy 1:1 Onboarding View

struct CoveOnboardingView: View {
    @ObservedObject var model: CoveOnboardingModel
    var onClose: (_ openSettings: Bool) -> Void

    @State private var welcomeStartTrigger = 0
    @State private var brandIconFrame: CGRect = CGRect(
        x: CoveOnboardingMetrics.gutter,
        y: (CoveOnboardingMetrics.gutter - 10) + (CoveOnboardingMetrics.headerHeight - 26) * 0.5,
        width: 26,
        height: 26
    )
    @State private var closeHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            CoveGlassWindowBackdrop()
                .allowsHitTesting(false)

            // Window background drag surface behind all step controls so grabbing any empty area
            // or the header bar drags the borderless onboarding window smoothly.
            CoveWindowDragHandle()

            if model.isFlowMounted {
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, CoveOnboardingMetrics.gutter)
                        .padding(.top, CoveOnboardingMetrics.gutter - 10)

                    stepContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.currentStep)
                }
            }

            if model.isShowingWelcome {
                CoveOnboardingWelcome(
                    externalStartTrigger: welcomeStartTrigger,
                    instantReveal: model.instantWelcomeReveal,
                    targetLogoFrame: brandIconFrame,
                    onReadyForPrewarm: {
                        if !model.isFlowMounted {
                            model.isFlowMounted = true
                        }
                    },
                    onBeginTransition: {
                        if !model.isFlowMounted { model.isFlowMounted = true }
                        model.isFlowSettled = true
                    },
                    onDockLogo: {
                        model.isBrandIconDocked = true
                    },
                    onCompleteTransition: {
                        model.isBrandIconDocked = true
                        model.isShowingWelcome = false
                    },
                    onClose: { finish(openSettings: false) }
                )
            }
        }
        .coordinateSpace(name: CoveOnboardingRootSpace.name)
        .onPreferenceChange(CoveBrandIconFrameKey.self) { frame in
            if frame.width > 0 && frame.height > 0 {
                brandIconFrame = frame
            }
        }
        .frame(
            minWidth: CoveOnboardingMetrics.minSize.width,
            maxWidth: CoveOnboardingMetrics.maxSize.width,
            minHeight: CoveOnboardingMetrics.minSize.height,
            maxHeight: CoveOnboardingMetrics.maxSize.height
        )
        .environment(\.colorScheme, .dark)
        .background(keyboardShortcuts)
        .onAppear { model.startPollingPermissions() }
        .onDisappear { model.stopPolling() }
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            // Explicit drag strip across the full header background
            CoveWindowDragHandle()

            HStack {
                brand
                Spacer(minLength: 0)
                closeButton
                    .opacity(model.isFlowSettled ? 1 : 0)
                    .offset(y: reduceMotion ? 0 : (model.isFlowSettled ? 0 : -8))
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.72).delay(0.08), value: model.isFlowSettled)
            }

            if model.currentStep != .ready {
                CoveStepRail(model: model)
                    .frame(maxWidth: 620)
                    .opacity(model.isFlowSettled ? 1 : 0)
                    .offset(y: reduceMotion ? 0 : (model.isFlowSettled ? 0 : -8))
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.74).delay(0.06), value: model.isFlowSettled)
            }
        }
        .frame(height: CoveOnboardingMetrics.headerHeight)
        .padding(.bottom, CoveSpace.lg)
    }

    private var brand: some View {
        HStack(spacing: CoveSpace.lg) {
            Image(nsImage: CoveOnboardingIconCache.appIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)
                .clipShape(CoveRadius.rect(CoveRadius.controlS))
                .opacity(model.isBrandIconDocked ? 1 : 0)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: CoveBrandIconFrameKey.self,
                            value: geo.frame(in: .named(CoveOnboardingRootSpace.name))
                        )
                    }
                )

            Text("Cove")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CoveGlassInk.primary)
                .opacity(model.isFlowSettled ? 1 : 0)
                .offset(x: reduceMotion ? 0 : (model.isFlowSettled ? 0 : -10))
                .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.56).delay(0.45), value: model.isFlowSettled)
        }
        .fixedSize()
        .allowsHitTesting(false)
    }

    private var closeButton: some View {
        let shape = CoveRadius.controlRect(forHeight: 28)
        return Button {
            finish(openSettings: false)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(closeHovered ? CoveGlassInk.primary : CoveGlassInk.muted)
                .frame(width: 28, height: 28)
                .background(
                    shape
                        .fill(closeHovered ? CoveGlassInk.fillHover : CoveGlassInk.fillRaised)
                        .overlay(
                            shape.strokeBorder(
                                closeHovered ? CoveGlassInk.hairlineStrong : CoveGlassInk.hairline,
                                lineWidth: 0.5
                            )
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { closeHovered = $0 }
        .help("Close Onboarding")
    }

    // MARK: - Step Content

    @ViewBuilder
    private var stepContent: some View {
        switch model.currentStep {
        case .permissions:
            VStack(spacing: 0) {
                permissionsStep
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 12)

                footerBar
                    .offset(y: reduceMotion ? 0 : (model.isFlowSettled ? 0 : 54))
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.78).delay(0.08), value: model.isFlowSettled)
            }
            .padding(.horizontal, CoveOnboardingMetrics.gutter)
            .padding(.bottom, CoveOnboardingMetrics.gutter - 12)

        case .experience:
            VStack(spacing: 0) {
                experienceStep
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                footerBar
            }
            .padding(.horizontal, CoveOnboardingMetrics.gutter)
            .padding(.bottom, CoveOnboardingMetrics.gutter - 12)

        case .launcher:
            VStack(spacing: 0) {
                launcherStep
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                footerBar
            }
            .padding(.horizontal, CoveOnboardingMetrics.gutter)
            .padding(.bottom, CoveOnboardingMetrics.gutter - 12)

        case .handoff:
            VStack(spacing: 0) {
                handoffStep
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                footerBar
            }
            .padding(.horizontal, CoveOnboardingMetrics.gutter)
            .padding(.bottom, CoveOnboardingMetrics.gutter - 12)

        case .ready:
            readyCompletionCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .padding(.horizontal, CoveOnboardingMetrics.gutter)
                .padding(.bottom, CoveOnboardingMetrics.gutter)
        }
    }

    // MARK: - Step 1: Exact Snapzy Permissions Grid + Bottom Privacy Band

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: CoveSpace.xl) {
                Text("Grant system access once.")
                    .font(.system(size: CoveOnboardingType.display - 4, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(CoveGlassInk.primary)

                VStack(alignment: .leading, spacing: CoveSpace.xs) {
                    Text("Cove runs 100% SIP-safe using standard macOS permissions and never injects code into Apple processes.")
                        .font(.system(size: CoveOnboardingType.lede))
                        .foregroundStyle(CoveGlassInk.body)
                    Text("You can grant or revoke any permission anytime in System Settings.")
                        .font(.system(size: CoveOnboardingType.lede))
                        .foregroundStyle(CoveGlassInk.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: CoveSpace.xl, alignment: .top), count: 4),
                spacing: CoveSpace.xl
            ) {
                snapzyPermissionCard(
                    title: "Accessibility",
                    isRequired: true,
                    promise: "Intercepts minimize cleanly and syncs Mini Player Like controls.",
                    assurances: [
                        "Zero duplicate Genie animations",
                        "Sub-millisecond Finder event tap",
                        "Never logs keystrokes",
                    ],
                    granted: model.accessibilityGranted,
                    actionTitle: "Grant Access",
                    action: model.requestAccessibility
                )

                snapzyPermissionCard(
                    title: "Screen Recording",
                    isRequired: true,
                    promise: "Captures crisp 2x Retina window textures right before Genie runs.",
                    assurances: [
                        "Held briefly in memory only",
                        "Nothing written to disk or sent",
                        "Graceful fallback if disabled",
                    ],
                    granted: model.screenRecordingGranted,
                    actionTitle: "Grant Access",
                    action: model.requestScreenRecording
                )

                snapzyPermissionCard(
                    title: "Full Disk Access",
                    isRequired: false,
                    promise: "Reads unread threads from Messages in strict read-only mode.",
                    assurances: [
                        "SQLITE_OPEN_READONLY on chat.db",
                        "Powers unread contact avatars",
                        "Never modifies messages",
                    ],
                    granted: model.fullDiskAccessGranted,
                    actionTitle: "Grant Access",
                    action: model.openFullDiskAccess
                )

                snapzyPermissionCard(
                    title: "Calendar",
                    isRequired: false,
                    promise: "Shows your live schedule in Calendar Quick-Peek & Inline Dock Pill.",
                    assurances: [
                        "Read-only EventKit access",
                        "Event dots & meeting links",
                        "Toggle Popover or Inline style",
                    ],
                    granted: model.calendarGranted,
                    actionTitle: "Grant Access",
                    action: model.requestCalendar
                )
            }

            // Exact Snapzy bottom 3-column Privacy Band
            VStack(alignment: .leading, spacing: CoveSpace.xl) {
                CoveOnboardingOverline("Privacy & Safety")

                HStack(alignment: .top, spacing: CoveSpace.xxl + CoveSpace.xs) {
                    privacyPromise(
                        symbol: "hand.tap",
                        title: "SIP Stays Enabled",
                        detail: "No code injection, no Dock binary patching; Dock.app stays alive in the background for Spaces & Mission Control."
                    )
                    privacyPromise(
                        symbol: "lock.shield",
                        title: "100% On-Device",
                        detail: "Zero telemetry, zero analytics, and zero background network calls."
                    )
                    privacyPromise(
                        symbol: "arrow.uturn.backward",
                        title: "Reversible Anytime",
                        detail: "Quit Cove at any moment and your built-in macOS Dock behaves identically."
                    )
                }
            }
            .padding(CoveSpace.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                CoveRadius.rect(CoveRadius.card)
                    .fill(Color.white.opacity(0.035))
                    .overlay(
                        CoveRadius.rect(CoveRadius.card)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private func snapzyPermissionCard(
        title: String,
        isRequired: Bool,
        promise: String,
        assurances: [String],
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: CoveSpace.xl) {
            HStack(spacing: CoveSpace.md) {
                CoveOnboardingOverline(title)
                Text(isRequired ? "REQUIRED" : "OPTIONAL")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(CoveGlassInk.body)
                    .padding(.horizontal, CoveSpace.md)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(isRequired ? 0.12 : 0.07)))
                Spacer(minLength: 0)
            }

            Text(promise)
                .font(.system(size: CoveOnboardingType.lede - 1.5, weight: .semibold))
                .foregroundStyle(CoveGlassInk.primary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: CoveSpace.md) {
                ForEach(assurances, id: \.self) { item in
                    HStack(alignment: .top, spacing: CoveSpace.md) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(CoveGlassInk.faint)
                            .padding(.top, 1)
                        Text(item)
                            .font(.system(size: CoveOnboardingType.caption))
                            .foregroundStyle(CoveGlassInk.body)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: CoveSpace.sm)

            if granted {
                HStack(spacing: CoveSpace.md) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.green)
                    Text("Granted")
                        .font(.system(size: CoveOnboardingType.body, weight: .medium))
                        .foregroundStyle(CoveGlassInk.body)
                }
                .frame(height: 32)
            } else {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: CoveOnboardingType.body, weight: .semibold))
                        .foregroundStyle(CoveGlassInk.primary)
                        .padding(.horizontal, CoveSpace.xl)
                        .frame(height: 32)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.14))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(CoveSpace.xxl)
        .frame(maxWidth: .infinity, minHeight: 238, alignment: .topLeading)
        .background(
            CoveRadius.rect(CoveRadius.card)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    CoveRadius.rect(CoveRadius.card)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )
        )
    }

    private func privacyPromise(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: CoveSpace.xl) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(CoveGlassInk.body)
                .frame(width: 26, height: 26)
                .background(CoveRadius.rect(CoveRadius.tile).fill(Color.white.opacity(0.10)))

            VStack(alignment: .leading, spacing: CoveSpace.xs) {
                Text(title)
                    .font(.system(size: CoveOnboardingType.body, weight: .semibold))
                    .foregroundStyle(CoveGlassInk.primary)
                Text(detail)
                    .font(.system(size: CoveOnboardingType.caption))
                    .foregroundStyle(CoveGlassInk.muted)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Step 2: Live Dock Configuration (Controls Your Real Dock)

    private var experienceStep: some View {
        HStack(alignment: .top, spacing: CoveOnboardingMetrics.columnGap) {
            VStack(alignment: .leading, spacing: CoveSpace.xl) {
                CoveOnboardingOverline("Live Configuration")
                Text("Shape your Dock.")
                    .font(.system(size: CoveOnboardingType.display, weight: .bold))
                    .tracking(CoveOnboardingType.displayTracking)
                    .foregroundStyle(CoveGlassInk.primary)
                Text("Every control adjusts your real Cove Dock live on screen so you can dial in edge, icon scale, and contextual pills right away.")
                    .font(.system(size: CoveOnboardingType.lede))
                    .foregroundStyle(CoveGlassInk.body)
                    .lineSpacing(4)
            }
            .frame(width: CoveOnboardingMetrics.railWidth, alignment: .leading)

            VStack(spacing: CoveSpace.xl) {
                glassCard {
                    HStack {
                        Text("Position on Screen")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Picker("", selection: $model.orientation) {
                            Text("Left").tag(1)
                            Text("Bottom").tag(0)
                            Text("Right").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                        .onChange(of: model.orientation) { _, _ in model.applyLivePreferences() }
                    }

                    Divider().overlay(CoveGlassInk.hairline)

                    HStack {
                        Text("Icon Size")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Slider(value: $model.tileSize, in: 32...84, step: 1)
                            .frame(width: 170)
                            .onChange(of: model.tileSize) { _, _ in model.applyLivePreferences() }
                        Text("\(Int(model.tileSize.rounded())) pt")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(CoveGlassInk.muted)
                            .frame(width: 40, alignment: .trailing)
                    }

                    Divider().overlay(CoveGlassInk.hairline)

                    HStack {
                        Text("Minimize Effect")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Picker("", selection: $model.minimizeEffect) {
                            Text("Genie").tag(0)
                            Text("Scale").tag(1)
                            Text("Suck").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                        .onChange(of: model.minimizeEffect) { _, _ in model.applyLivePreferences() }
                    }
                }

                glassCard {
                    Toggle(isOn: $model.showMiniPlayer) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Inline Now Playing Mini Player")
                                .font(.system(size: 13, weight: .medium))
                            Text("Stays visible across pauses and track transitions; hides when idle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(CoveGlassInk.muted)
                        }
                    }
                    .toggleStyle(.switch)
                    .onChange(of: model.showMiniPlayer) { _, _ in model.applyLivePreferences() }

                    Divider().overlay(CoveGlassInk.hairline)

                    HStack {
                        Toggle(isOn: $model.showMessagesPill) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Messages Unread Avatars Pill")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Circular contact avatars with sender names and unread dots")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CoveGlassInk.muted)
                            }
                        }
                        .toggleStyle(.switch)
                        .onChange(of: model.showMessagesPill) { _, _ in model.applyLivePreferences() }

                        Button(model.previewMessages ? "Hide Preview" : "Preview Live") {
                            model.setPreviewMessages(!model.previewMessages)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Step 3: Integrated ZApps Launcher Choice & Verified Benchmarks

    private var launcherStep: some View {
        HStack(alignment: .top, spacing: CoveOnboardingMetrics.columnGap) {
            VStack(alignment: .leading, spacing: CoveSpace.xl) {
                CoveOnboardingOverline("App Launcher")
                Text("Replace Apps with ZApps?")
                    .font(.system(size: CoveOnboardingType.display, weight: .bold))
                    .tracking(CoveOnboardingType.displayTracking)
                    .foregroundStyle(CoveGlassInk.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Cove includes ZApps — a native Zig and Liquid Glass launcher placed right beside Finder. Keep macOS Apps or switch to ZApps now; you can toggle anytime in Settings.")
                    .font(.system(size: CoveOnboardingType.lede))
                    .foregroundStyle(CoveGlassInk.body)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: CoveSpace.md) {
                    HStack(spacing: CoveSpace.sm) {
                        HStack(spacing: 4) {
                            CoveKeycapChip(label: "⌥", emphasis: true)
                            CoveKeycapChip(label: "Space", emphasis: true)
                        }
                        Text("Toggle ZApps anywhere")
                            .font(.system(size: CoveOnboardingType.caption))
                            .foregroundStyle(CoveGlassInk.muted)
                    }

                    HStack(spacing: CoveSpace.sm) {
                        CoveKeycapChip(label: "4–5 Fingers", emphasis: false)
                        Text("Pinch in to open · spread out to close")
                            .font(.system(size: CoveOnboardingType.caption))
                            .foregroundStyle(CoveGlassInk.muted)
                    }
                }
                .padding(.top, CoveSpace.sm)
            }
            .frame(width: CoveOnboardingMetrics.railWidth, alignment: .leading)

            VStack(spacing: CoveSpace.xl) {
                glassCard {
                    HStack(spacing: CoveSpace.lg) {
                        launcherChoiceTile(
                            title: "ZApps",
                            badge: "ZIG ENGINE",
                            badgeEmphasis: true,
                            detail: "In-process Zig core beside Finder with 1:1 Liquid Glass and zero background daemons.",
                            selected: model.useZAppsLauncher
                        ) {
                            if !model.useZAppsLauncher {
                                model.useZAppsLauncher = true
                                model.applyLivePreferences()
                            }
                        }

                        launcherChoiceTile(
                            title: "macOS Apps",
                            badge: "NATIVE",
                            badgeEmphasis: false,
                            detail: "Keep Apple's built-in Spotlight Apps launcher on the Dock with zero ZApps footprint.",
                            selected: !model.useZAppsLauncher
                        ) {
                            if model.useZAppsLauncher {
                                model.useZAppsLauncher = false
                                model.applyLivePreferences()
                            }
                        }
                    }

                    Divider().overlay(CoveGlassInk.hairline)

                    HStack(alignment: .center, spacing: CoveSpace.xxl) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("4–5 Finger Trackpad Pinch Gesture")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(model.useZAppsLauncher ? CoveGlassInk.primary : CoveGlassInk.muted)
                            Text("Pinch in to open ZApps; spread out to close without triggering Show Desktop")
                                .font(.system(size: 11.5))
                                .foregroundStyle(CoveGlassInk.muted)
                        }
                        Spacer(minLength: 0)
                        Toggle("", isOn: $model.zappsTrackpadPinchEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(!model.useZAppsLauncher)
                            .onChange(of: model.zappsTrackpadPinchEnabled) { _, _ in model.applyLivePreferences() }
                    }
                    .opacity(model.useZAppsLauncher ? 1.0 : 0.48)
                }

                glassCard {
                    HStack(alignment: .firstTextBaseline) {
                        CoveOnboardingOverline("Measured Performance")
                        Spacer(minLength: 0)
                        Text("Apple M1 · 8 GB · macOS 27 · 100 Apps")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CoveGlassInk.faint)
                    }

                    VStack(spacing: 0) {
                        HStack(spacing: CoveSpace.md) {
                            Text("Metric")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("ZApps (Zig)")
                                .frame(width: 82, alignment: .trailing)
                                .foregroundStyle(CoveGlassInk.primary)
                            Text("macOS Apps")
                                .frame(width: 82, alignment: .trailing)
                            Text("Gain")
                                .frame(width: 90, alignment: .trailing)
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CoveGlassInk.faint)
                        .padding(.bottom, CoveSpace.sm)

                        Divider().overlay(CoveGlassInk.hairline)

                        benchmarkRow("Search Latency (p50)", zapps: "0.79 µs", native: "122.8 ms", delta: "155,000×")
                        benchmarkRow("Active RAM (Open)", zapps: "41.5 MB", native: "161.5 MB", delta: "3.9× less")
                        benchmarkRow("Idle RAM (20s Trim)", zapps: "24.2 MB", native: "163.0 MB", delta: "6.7× less")
                        benchmarkRow("Window Open (Warm)", zapps: "49.7 ms", native: "123.8 ms", delta: "2.5× faster")
                        benchmarkRow("Idle CPU (5s Kernel)", zapps: "0.03%", native: "0.25%", delta: "7.3× less", showDivider: false)
                    }

                    Divider().overlay(CoveGlassInk.hairline)

                    Text("0 B heap allocations on hot search & 120 Hz trackpad gesture (20.4 ns/frame) · ~158 KiB static Zig SoA index.")
                        .font(.system(size: 11))
                        .foregroundStyle(CoveGlassInk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func launcherChoiceTile(
        title: String,
        badge: String,
        badgeEmphasis: Bool,
        detail: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = CoveRadius.rect(CoveRadius.controlL)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: CoveSpace.md) {
                HStack(spacing: CoveSpace.sm) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CoveGlassInk.primary)

                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(CoveGlassInk.body)
                        .padding(.horizontal, CoveSpace.sm)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(badgeEmphasis ? 0.14 : 0.07)))

                    Spacer(minLength: 0)

                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selected ? CoveGlassInk.primary : CoveGlassInk.faint)
                }

                Text(detail)
                    .font(.system(size: CoveOnboardingType.caption))
                    .foregroundStyle(selected ? CoveGlassInk.body : CoveGlassInk.muted)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(CoveSpace.xl)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .background(
                shape
                    .fill(selected ? CoveGlassInk.fillHover : CoveGlassInk.fillQuiet)
                    .overlay(
                        shape.strokeBorder(
                            selected ? Color.white.opacity(0.32) : CoveGlassInk.hairline,
                            lineWidth: selected ? 1.0 : 0.5
                        )
                    )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func benchmarkRow(
        _ metric: String,
        zapps: String,
        native: String,
        delta: String,
        showDivider: Bool = true
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: CoveSpace.md) {
                Text(metric)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(CoveGlassInk.body)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(zapps)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CoveGlassInk.primary)
                    .frame(width: 82, alignment: .trailing)

                Text(native)
                    .font(.system(size: 12, weight: .regular).monospacedDigit())
                    .foregroundStyle(CoveGlassInk.muted)
                    .frame(width: 82, alignment: .trailing)

                Text(delta)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CoveGlassInk.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.11)))
                    .fixedSize()
                    .frame(width: 90, alignment: .trailing)
            }
            .padding(.vertical, 6.5)

            if showDivider {
                Divider().overlay(CoveGlassInk.hairline.opacity(0.6))
            }
        }
    }

    // MARK: - Step 4: Clean Desktop Handoff

    private var handoffStep: some View {
        HStack(alignment: .top, spacing: CoveOnboardingMetrics.columnGap) {
            VStack(alignment: .leading, spacing: CoveSpace.xl) {
                CoveOnboardingOverline("Desktop Setup")
                Text("One clean Dock.")
                    .font(.system(size: CoveOnboardingType.display, weight: .bold))
                    .tracking(CoveOnboardingType.displayTracking)
                    .foregroundStyle(CoveGlassInk.primary)
                Text("Cove automatically suppresses Apple's Dock bar while keeping Dock.app alive in the background for Spaces, Mission Control, and Cmd+Tab — restoring everything automatically when you quit.")
                    .font(.system(size: CoveOnboardingType.lede))
                    .foregroundStyle(CoveGlassInk.body)
                    .lineSpacing(4)
            }
            .frame(width: CoveOnboardingMetrics.railWidth, alignment: .leading)

            glassCard {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Quick Keyboard Shortcut")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Press anywhere on macOS to toggle built-in Dock auto-hide")
                            .font(.system(size: 12))
                            .foregroundStyle(CoveGlassInk.muted)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        CoveKeycapChip(label: "⌥", emphasis: true)
                        CoveKeycapChip(label: "⌘", emphasis: true)
                        CoveKeycapChip(label: "D", emphasis: true)
                    }
                }

                Divider().overlay(CoveGlassInk.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    stepBullet("1", "Apple's Dock bar is blocked automatically while Cove runs (hover, drag, fullscreen dig & ⌥⌘D).")
                    stepBullet("2", "Dock.app stays alive in the background so Spaces, Mission Control & badges work normally.")
                    stepBullet("3", "Quitting Cove (or even a crash) restores your original macOS Dock settings automatically.")
                }

                Button {
                    model.openSystemDockSettings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                        Text("Open Desktop & Dock Settings")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(CoveGlassInk.primary)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                            )
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func stepBullet(_ n: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text(n)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(CoveGlassInk.primary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(CoveGlassInk.fillHover))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(CoveGlassInk.body)
        }
    }

    // MARK: - Step 4: Exact Snapzy Completion Card (56pt Icon + 2×2 Capability Cards + Action Bar)

    private var readyCompletionCard: some View {
        VStack(spacing: CoveSpace.huge) {
            VStack(spacing: CoveSpace.xxl) {
                Image(nsImage: CoveOnboardingIconCache.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 56, height: 56)
                    .clipShape(CoveRadius.rect(CoveRadius.card))
                    .shadow(color: .black.opacity(0.36), radius: 14, y: 6)

                VStack(spacing: CoveSpace.lg) {
                    CoveOnboardingOverline("All Set")

                    Text("You're ready to use Cove.")
                        .font(.system(size: CoveOnboardingType.title, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(CoveGlassInk.primary)

                    Text("Everything runs natively in C, Objective-C, Zig, and Metal. Right-click the Dock separator or press ⌘, anytime to customize Cove.")
                        .font(.system(size: CoveOnboardingType.lede))
                        .foregroundStyle(CoveGlassInk.body)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .frame(maxWidth: 560)
                }
            }

            VStack(spacing: CoveSpace.lg) {
                HStack(spacing: CoveSpace.lg) {
                    capabilityCard(
                        icon: "sparkles",
                        shortcut: "⌘M",
                        title: "Metal Genie, Scale & Suck",
                        detail: "Zero-duplicate window minimize with crisp 2x Retina snapshots."
                    )
                    capabilityCard(
                        icon: "music.note",
                        shortcut: "⏯",
                        title: "Inline Mini Player",
                        detail: "Continuous Now Playing across Apple Music, Spotify, SodaMusic, and browsers."
                    )
                }
                HStack(spacing: CoveSpace.lg) {
                    capabilityCard(
                        icon: "message.fill",
                        shortcut: "SMS",
                        title: "Unread Messages Pill",
                        detail: "Circular avatars with sender names and instant click-to-jump."
                    )
                    capabilityCard(
                        icon: "square.grid.3x3.fill",
                        shortcut: "⌥Space",
                        title: "ZApps (Zig Launcher)",
                        detail: "0.79 µs search & 4–5 finger pinch right beside Finder, or keep macOS Apps."
                    )
                }
            }
            .frame(maxWidth: 740)

            HStack(spacing: CoveSpace.lg) {
                communityLinkPill(title: "GitHub Repository", icon: "star.fill", url: "https://github.com/williamcachamwri/Cove")
                Button {
                    finish(openSettings: true)
                } label: {
                    HStack(spacing: CoveSpace.sm) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CoveGlassInk.muted)
                        Text("Open Settings")
                            .font(.system(size: CoveOnboardingType.caption, weight: .medium))
                            .foregroundStyle(CoveGlassInk.body)
                    }
                    .padding(.horizontal, CoveSpace.xl)
                    .frame(height: 30)
                    .background(Capsule(style: .continuous).fill(CoveGlassInk.fillQuiet))
                    .overlay(Capsule(style: .continuous).strokeBorder(CoveGlassInk.hairline, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: CoveSpace.xl) {
                CoveFloatingActionBar(
                    skipTitle: nil,
                    continueTitle: "Start Using Cove",
                    continueKey: "\u{21A9}",
                    onSkip: nil,
                    onContinue: { finish(openSettings: false) }
                )

                Button {
                    model.goBack()
                } label: {
                    Text("Review setup")
                        .font(.system(size: CoveOnboardingType.caption))
                        .foregroundStyle(CoveGlassInk.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 760)
    }

    private func capabilityCard(icon: String, shortcut: String, title: String, detail: String) -> some View {
        let shape = CoveRadius.rect(CoveRadius.card)
        return VStack(alignment: .leading, spacing: CoveSpace.lg) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(CoveGlassInk.body)
                    .frame(width: 26, height: 26)
                    .background(CoveRadius.rect(CoveRadius.tile).fill(CoveGlassInk.fillRaised))
                Spacer(minLength: 0)
                CoveKeycapChip(label: shortcut)
            }

            VStack(alignment: .leading, spacing: CoveSpace.xxs) {
                Text(title)
                    .font(.system(size: CoveOnboardingType.body, weight: .semibold))
                    .foregroundStyle(CoveGlassInk.primary)
                Text(detail)
                    .font(.system(size: CoveOnboardingType.caption))
                    .foregroundStyle(CoveGlassInk.muted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(CoveSpace.xxl)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(shape.fill(CoveGlassInk.fillQuiet))
        .overlay(shape.strokeBorder(CoveGlassInk.hairline, lineWidth: 0.5))
    }

    private func communityLinkPill(title: String, icon: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: CoveSpace.sm) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(CoveGlassInk.muted)
                Text(title)
                    .font(.system(size: CoveOnboardingType.caption, weight: .medium))
                    .foregroundStyle(CoveGlassInk.body)
            }
            .padding(.horizontal, CoveSpace.xl)
            .frame(height: 30)
            .background(Capsule(style: .continuous).fill(CoveGlassInk.fillQuiet))
            .overlay(Capsule(style: .continuous).strokeBorder(CoveGlassInk.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func glassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            CoveRadius.rect(CoveRadius.card)
                .fill(CoveGlassInk.fillRaised)
                .overlay(
                    CoveRadius.rect(CoveRadius.card)
                        .strokeBorder(CoveGlassInk.hairline, lineWidth: 0.5)
                )
        )
    }

    // MARK: - Footer & Keyboard Shortcuts

    private var footerBar: some View {
        HStack(spacing: CoveSpace.xxl) {
            HStack(spacing: CoveSpace.md) {
                CoveKeycapChip(label: "esc")
                Text(model.currentStep == .permissions ? "Close" : "Go back")
                    .font(.system(size: CoveOnboardingType.caption))
                    .foregroundStyle(CoveGlassInk.muted)
            }

            Spacer()

            CoveFloatingActionBar(
                skipTitle: model.currentStep == .permissions ? "Skip" : "Back",
                continueTitle: "Continue",
                continueKey: "\u{21A9}",
                onSkip: {
                    if model.currentStep == .permissions {
                        finish(openSettings: false)
                    } else {
                        model.goBack()
                    }
                },
                onContinue: {
                    model.advance()
                }
            )
        }
        .frame(height: CoveOnboardingMetrics.footerHeight)
        .padding(.top, CoveSpace.lg)
    }

    private var keyboardShortcuts: some View {
        ZStack {
            Button("") {
                if model.isShowingWelcome {
                    welcomeStartTrigger += 1
                } else if model.currentStep == .ready {
                    finish(openSettings: false)
                } else {
                    model.advance()
                }
            }
            .keyboardShortcut(.defaultAction)

            Button("") {
                if model.isShowingWelcome {
                    finish(openSettings: false)
                } else if model.currentStep == .permissions {
                    finish(openSettings: false)
                } else {
                    model.goBack()
                }
            }
            .keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func finish(openSettings: Bool) {
        if model.previewMessages {
            model.setPreviewMessages(false)
        }
        if let p = model.controller?.model.preferences {
            p.hasCompletedOnboarding = true
            p.save()
        }
        onClose(openSettings)
    }
}

// MARK: - Objective-C Bridge (Snapzy Borderless Draggable WindowController 1:1)

private final class CoveBorderlessOnboardingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
@objc(CoveOnboardingBridge)
public final class CoveOnboardingBridge: NSObject, NSWindowDelegate {
    @objc public static let shared = CoveOnboardingBridge()

    private var window: NSWindow?
    private var model: CoveOnboardingModel?

    @objc public var isVisible: Bool { window?.isVisible ?? false }

    @objc public func show(withDockController controller: DKDockBarController,
                           onFinish: ((Bool) -> Void)?) {
        let m = CoveOnboardingModel(controller: controller)
        m.isShowingWelcome = true
        m.isFlowMounted = false
        m.isFlowSettled = false
        m.isBrandIconDocked = false
        m.instantWelcomeReveal = false
        m.currentStep = .permissions
        self.model = m

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let win = makeWindow(model: m) { [weak self] openSettings in
            self?.dismiss()
            onFinish?(openSettings)
        }
        self.window?.orderOut(nil)
        self.window = win
        win.setFrame(Self.preferredFrame(), display: false)
        win.alphaValue = 0
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            win.animator().alphaValue = 1
        }
    }

    @objc public func createForTesting(withDockController controller: DKDockBarController) -> NSWindow {
        let m = CoveOnboardingModel(controller: controller)
        self.model = m
        let win = makeWindow(model: m) { _ in }
        self.window = win
        return win
    }

    /// Pass -1 to force the Welcome aurora screen into its fully revealed hero state (for tests/screenshots),
    /// or 0..4 to jump straight to step 1..5.
    @objc public func jumpToStepForTesting(_ stepIndex: Int) {
        if stepIndex < 0 {
            model?.instantWelcomeReveal = true
            model?.isShowingWelcome = true
            model?.isFlowMounted = false
            model?.isFlowSettled = false
            model?.isBrandIconDocked = false
            return
        }
        model?.isShowingWelcome = false
        model?.isFlowMounted = true
        model?.isFlowSettled = true
        model?.isBrandIconDocked = true
        if let step = CoveOnboardingStep(rawValue: stepIndex) {
            model?.currentStep = step
        }
    }

    private static func preferredFrame(on screen: NSScreen? = nil) -> NSRect {
        let visible = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let inset = CoveOnboardingMetrics.screenMargin * 2
        let maxW = min(CoveOnboardingMetrics.maxSize.width, max(visible.width - inset, 640))
        let maxH = min(CoveOnboardingMetrics.maxSize.height, max(visible.height - inset, 500))
        let minW = min(CoveOnboardingMetrics.minSize.width, maxW)
        let minH = min(CoveOnboardingMetrics.minSize.height, maxH)
        let w = min(max(visible.width * CoveOnboardingMetrics.screenFill, minW), maxW).rounded()
        let h = min(max(visible.height * CoveOnboardingMetrics.screenFill, minH), maxH).rounded()
        return NSRect(
            x: (visible.midX - w / 2).rounded(),
            y: (visible.midY - h / 2).rounded(),
            width: w,
            height: h
        )
    }

    private func dismiss() {
        model?.stopPolling()
        guard let win = window else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            win.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                win.orderOut(nil)
                win.contentView = nil
                self?.window = nil
                if !CoveSettingsBridge.shared.isWindowCreated {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        })
    }

    private func makeWindow(model: CoveOnboardingModel, onClose: @escaping (Bool) -> Void) -> NSWindow {
        let win = CoveBorderlessOnboardingWindow(
            contentRect: Self.preferredFrame(),
            styleMask: [.borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to Cove"
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.level = .normal
        win.collectionBehavior = [.fullScreenAuxiliary]
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isMovable = true
        win.isMovableByWindowBackground = true
        win.appearance = NSAppearance(named: .darkAqua)

        let hosting = CoveDraggableHostingView(
            rootView: CoveOnboardingView(model: model, onClose: onClose)
        )
        hosting.sizingOptions = [.minSize, .maxSize]
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = CoveOnboardingMetrics.windowRadius
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        hosting.layer?.drawsAsynchronously = true

        win.contentView = hosting
        return win
    }
}
