import AppKit
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private enum ContextualEdge: Equatable {
    case left
    case right
    case top
    case bottom
    case centerFallback
}

private struct MinimalPresentation {
    let edge: ContextualEdge
    let isFallback: Bool
    let size: NSSize
    let cornerRadius: CGFloat
}

/// Borderless, non-activating glass HUD panel shown during active edge interactions.
@MainActor
final class FloatingHUDPanel {
    static let shared = FloatingHUDPanel()

    private var panel: NonActivatingHUDPanel?
    private var effectView: NSVisualEffectView?
    private var hostingView: NSHostingView<HUDRootView>?
    private var currentMode: HUDMode = .full
    private var lastContextualEdge: ContextualEdge?

    private init() {}

    func show(mode: HUDMode) {
        guard mode != .hidden else {
            hide()
            return
        }

        let presentation = resolvePresentation(for: mode)
        let rootView = HUDRootView(
            router: ZoneRouter.shared,
            settings: PadSettings.shared,
            mode: mode,
            edge: presentation.edge,
            isFallback: presentation.isFallback
        )
        currentMode = mode

        if panel == nil {
            createPanel(size: presentation.size, cornerRadius: presentation.cornerRadius, rootView: rootView)
        } else {
            hostingView?.rootView = rootView
        }

        positionPanel(size: presentation.size, edge: presentation.edge, mode: mode)
        let contentBounds = panel?.contentView?.bounds ?? NSRect(origin: .zero, size: presentation.size)
        effectView?.frame = contentBounds
        effectView?.layer?.cornerRadius = presentation.cornerRadius
        hostingView?.frame = contentBounds

        panel?.invalidateShadow()
        panel?.orderFrontRegardless()
    }

    func hide() {
        lastContextualEdge = nil
        panel?.orderOut(nil)
    }

    private func resolvePresentation(for mode: HUDMode) -> MinimalPresentation {
        if mode == .full {
            return MinimalPresentation(
                edge: .bottom,
                isFallback: false,
                size: NSSize(width: 548, height: 278),
                cornerRadius: 20
            )
        }

        let router = ZoneRouter.shared
        let activeEdge: ContextualEdge?
        if router.activeZone == .leftBrightness {
            activeEdge = .left
        } else if router.activeZone == .rightVolume {
            activeEdge = .right
        } else if case .topButton = router.activeZone {
            activeEdge = .top
        } else if router.flashedButtonIndex != nil || router.statusMessage != nil {
            activeEdge = .top
        } else if router.activeZone == .bottomMedia || router.bottomPulseText != nil {
            activeEdge = .bottom
        } else {
            activeEdge = nil
        }

        if let activeEdge {
            lastContextualEdge = activeEdge
            switch activeEdge {
            case .left, .right:
                return MinimalPresentation(
                    edge: activeEdge,
                    isFallback: false,
                    size: NSSize(width: 74, height: 148),
                    cornerRadius: 24
                )
            case .top:
                return MinimalPresentation(
                    edge: .top,
                    isFallback: false,
                    size: NSSize(width: 260, height: 44),
                    cornerRadius: 22
                )
            case .bottom:
                return MinimalPresentation(
                    edge: .bottom,
                    isFallback: false,
                    size: NSSize(width: 296, height: 46),
                    cornerRadius: 23
                )
            case .centerFallback:
                break
            }
        }

        let fallbackEdge = lastContextualEdge ?? .centerFallback
        return MinimalPresentation(
            edge: fallbackEdge,
            isFallback: true,
            size: NSSize(width: 220, height: 44),
            cornerRadius: 22
        )
    }

    private func createPanel(size: NSSize, cornerRadius: CGFloat, rootView: HUDRootView) {
        let p = NonActivatingHUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.appearance = NSAppearance(named: .darkAqua)

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            // Let SwiftUI GlassEffectContainer + .glassEffect render clean native Liquid Glass
            // without double-layered NSVisualEffectView backing or clipped window shadows.
            p.hasShadow = false
            let container = NSView(frame: NSRect(origin: .zero, size: size))
            container.wantsLayer = true
            container.layer?.backgroundColor = NSColor.clear.cgColor
            container.autoresizingMask = [.width, .height]
            container.addSubview(hosting)
            p.contentView = container
        } else {
            p.hasShadow = true
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.cornerCurve = .continuous
            effect.layer?.masksToBounds = true
            effect.autoresizingMask = [.width, .height]
            effect.addSubview(hosting)
            p.contentView = effect
            effectView = effect
        }

        panel = p
        hostingView = hosting
    }

    private func positionPanel(size: NSSize, edge: ContextualEdge, mode: HUDMode) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let screen else { return }

        let visible = screen.visibleFrame
        let rawX: CGFloat
        let rawY: CGFloat

        if mode == .full {
            rawX = visible.midX - size.width * 0.5
            rawY = visible.minY + 28
        } else {
            switch edge {
            case .left:
                rawX = visible.minX + 18
                rawY = visible.midY - size.height * 0.5
            case .right:
                rawX = visible.maxX - size.width - 18
                rawY = visible.midY - size.height * 0.5
            case .top:
                rawX = visible.midX - size.width * 0.5
                rawY = visible.maxY - size.height - 16
            case .bottom, .centerFallback:
                rawX = visible.midX - size.width * 0.5
                rawY = visible.minY + 20
            }
        }

        let safe = visible.insetBy(dx: 12, dy: 12)
        let clampedX = max(safe.minX, min(rawX, safe.maxX - size.width))
        let clampedY = max(safe.minY, min(rawY, safe.maxY - size.height))
        panel.setFrame(NSRect(x: clampedX, y: clampedY, width: size.width, height: size.height), display: true)
    }
}

private struct HUDRootView: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings
    let mode: HUDMode
    let edge: ContextualEdge
    let isFallback: Bool

    var body: some View {
        switch mode {
        case .full:
            FullPadMapView(router: router, settings: settings)
        case .minimal:
            MinimalHUDView(router: router, settings: settings, edge: edge, isFallback: isFallback)
        case .hidden:
            EmptyView()
        }
    }
}

private struct TopButtonTileView: View {
    let button: TopButtonConfig
    let iconName: String
    let label: String
    let isFlashed: Bool
    let isHovered: Bool

    private var isHighlighted: Bool {
        isFlashed || isHovered
    }

    private var foregroundColor: Color {
        isHighlighted ? Color.black : Color.orange.opacity(0.95)
    }

    private var fillColor: Color {
        if isFlashed { return Color.orange }
        if isHovered { return Color.orange.opacity(0.84) }
        return Color.orange.opacity(0.16)
    }

    private var borderColor: Color {
        if isFlashed { return Color.white.opacity(0.92) }
        return Color.orange.opacity(isHighlighted ? 1.0 : 0.42)
    }

    private var borderWidth: CGFloat {
        isHighlighted ? 1.4 : 0.85
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(foregroundColor)
        .background(tileShape.fill(fillColor))
        .overlay(tileShape.strokeBorder(borderColor, lineWidth: borderWidth))
    }
}

private struct FullPadMapView: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings

    private func displayLabel(for btn: TopButtonConfig) -> String {
        let trimmed = btn.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? btn.action.defaultLabel : trimmed
    }

    private func iconName(for btn: TopButtonConfig) -> String {
        if btn.action == .mute {
            return router.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        }
        return btn.action.systemImage
    }

    private var outerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
    }

    private var rimGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.36),
                Color.white.opacity(0.10),
                Color.white.opacity(0.16),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var centerCardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
    }

    private var centerCardStroke: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                padContent
                    .glassEffect(.regular.tint(Color.black.opacity(0.18)), in: outerShape)
                    .overlay(outerShape.strokeBorder(rimGradient, lineWidth: 0.9))
            }
        } else {
            padContent
                .background(outerShape.fill(Color.black.opacity(0.16)))
                .overlay(outerShape.strokeBorder(rimGradient, lineWidth: 1.0))
        }
    }

    @ViewBuilder
    private var padContent: some View {
        VStack(spacing: 8) {
            // Orange Top Row: 5 equal buttons with full clean labels
            topButtonsRow
                .frame(height: 48)

            // Middle: Yellow Left Slider | Center Status | Cyan Right Slider
            middleSlidersRow
                .frame(maxHeight: .infinity)

            // Green Bottom Edge: Split left (<<) / right (>>) feedback for BOTH Tap and Drag
            BottomMediaBarHUD(router: router, settings: settings)
                .frame(height: 36)
        }
        .padding(12)
        .frame(width: 548, height: 278)
    }

    @ViewBuilder
    private var topButtonsRow: some View {
        HStack(spacing: 6) {
            ForEach(settings.topButtons) { btn in
                TopButtonTileView(
                    button: btn,
                    iconName: iconName(for: btn),
                    label: displayLabel(for: btn),
                    isFlashed: router.flashedButtonIndex == btn.index,
                    isHovered: router.hoveredButtonIndex == btn.index
                )
            }
        }
    }

    @ViewBuilder
    private var middleSlidersRow: some View {
        HStack(spacing: 8) {
            VerticalSliderHUD(
                title: "BRT",
                symbol: "sun.max.fill",
                color: .yellow,
                level: router.brightnessLevel,
                subtitle: router.brightnessTarget.rawValue,
                isActive: router.activeZone == .leftBrightness
            )
            .frame(width: 68)

            centerStatusCard

            VerticalSliderHUD(
                title: "VOL",
                symbol: router.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                color: .cyan,
                level: router.isMuted ? 0 : router.volumeLevel,
                subtitle: router.isMuted ? "Muted" : nil,
                isActive: router.activeZone == .rightVolume
            )
            .frame(width: 68)
        }
    }

    @ViewBuilder
    private var centerStatusCard: some View {
        ZStack {
            centerCardShape
                .fill(Color.white.opacity(0.06))
                .overlay(centerCardShape.strokeBorder(centerCardStroke, lineWidth: 0.85))
            VStack(spacing: 6) {
                centerHeadline

                if router.fineControl {
                    Text("FINE ×4 (⇧⌥)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10)
        }
    }

    @ViewBuilder
    private var centerHeadline: some View {
        if let cancelled = router.cancelledMessage {
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(cancelled)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(Color.red.opacity(0.92))
        } else if let hoverIdx = router.hoveredButtonIndex,
                  settings.topButtons.indices.contains(hoverIdx) {
            Text("Release: \(displayLabel(for: settings.topButtons[hoverIdx]))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
        } else if let msg = router.statusMessage {
            Text(msg)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
        } else if router.isPassthrough {
            Text("2-Finger Passthrough")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        } else if router.activeZone == .leftBrightness {
            Text(brightnessHeadline)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.yellow)
        } else if router.activeZone == .rightVolume {
            Text(volumeHeadline)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.cyan)
        } else if router.activeZone == .bottomMedia || router.bottomPulseText != nil {
            bottomMediaHintView
        } else {
            Text("Top & bottom apply on lift · veer to cancel")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    private var bottomMediaHintText: String {
        if let p = router.bottomPulseText { return p }
        if router.bottomHoverSide < 0 {
            let prefix = settings.doubleTapToSeek ? "2× Tap: −5s" : "Tap: −5s"
            return "\(prefix)  ·  Swipe: Prev"
        }
        if router.bottomHoverSide > 0 {
            let prefix = settings.doubleTapToSeek ? "2× Tap: +5s" : "Tap: +5s"
            return "\(prefix)  ·  Swipe: Next"
        }
        let tapHint = settings.doubleTapToSeek ? "2× Tap: ±5s" : "Tap: ±5s"
        return "\(tapHint)  ·  Swipe: Prev / Next"
    }

    @ViewBuilder
    private var bottomMediaHintView: some View {
        VStack(spacing: 2) {
            Text(bottomMediaHintText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if router.bottomArmedDirection != 0 {
                Text("Move up or back to cancel")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var brightnessHeadline: String {
        if let lvl = router.brightnessLevel {
            return "Brightness \(Int((lvl * 100).rounded()))%"
        }
        return "Brightness (\(router.brightnessTarget.rawValue))"
    }

    private var volumeHeadline: String {
        if router.isMuted { return "Volume Muted" }
        if let lvl = router.volumeLevel {
            return "Volume \(Int((lvl * 100).rounded()))%"
        }
        return "Volume"
    }
}

private struct BottomMediaBarHUD: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings

    private var leftFired: Bool { router.bottomDirection < 0 }
    private var rightFired: Bool { router.bottomDirection > 0 }
    private var leftHover: Bool {
        router.bottomDirection == 0 && router.activeZone == .bottomMedia && router.bottomHoverSide < 0
    }
    private var rightHover: Bool {
        router.bottomDirection == 0 && router.activeZone == .bottomMedia && router.bottomHoverSide > 0
    }
    private var anyActive: Bool {
        leftFired || rightFired || leftHover || rightHover
    }

    private var leftForegroundColor: Color {
        if leftFired { return Color.black }
        return leftHover ? Color.white : Color.green
    }

    private var leftBackgroundColor: Color {
        if leftFired { return Color.green }
        return leftHover ? Color.green.opacity(0.45) : Color.green.opacity(0.14)
    }

    private var rightForegroundColor: Color {
        if rightFired { return Color.black }
        return rightHover ? Color.white : Color.green
    }

    private var rightBackgroundColor: Color {
        if rightFired { return Color.green }
        return rightHover ? Color.green.opacity(0.45) : Color.green.opacity(0.14)
    }

    private var halfShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
    }

    private var containerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
    }

    private var idleHintText: String {
        settings.doubleTapToSeek ? "2× Tap: ±5s  ·  Swipe: Prev / Next" : "Tap: ±5s  ·  Swipe: Prev / Next"
    }

    var body: some View {
        ZStack {
            HStack(spacing: 4) {
                leftHalf
                rightHalf
            }

            centerOverlay
        }
        .padding(2)
        .background(containerShape.fill(Color.green.opacity(0.08)))
        .overlay(
            containerShape.strokeBorder(
                Color.green.opacity(anyActive ? 0.95 : 0.42),
                lineWidth: anyActive ? 1.4 : 0.85
            )
        )
    }

    @ViewBuilder
    private var leftHalf: some View {
        HStack(spacing: 6) {
            Image(systemName: "backward.fill")
                .font(.system(size: 11, weight: .bold))
            Text("−5s / ⏮")
                .font(.system(size: 10, weight: .semibold))
            Spacer()
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(leftForegroundColor)
        .background(halfShape.fill(leftBackgroundColor))
    }

    @ViewBuilder
    private var rightHalf: some View {
        HStack(spacing: 6) {
            Spacer()
            Text("+5s / ⏭")
                .font(.system(size: 10, weight: .semibold))
            Image(systemName: "forward.fill")
                .font(.system(size: 11, weight: .bold))
        }
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(rightForegroundColor)
        .background(halfShape.fill(rightBackgroundColor))
    }

    @ViewBuilder
    private var centerOverlay: some View {
        if let pulse = router.bottomPulseText {
            Text(pulse)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.65)))
        } else {
            Text(idleHintText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.green.opacity(anyActive ? 0.95 : 0.78))
        }
    }
}

private struct VerticalSliderHUD: View {
    let title: String
    let symbol: String
    let color: Color
    let level: Float?
    let subtitle: String?
    let isActive: Bool

    private var clampedFraction: CGFloat {
        CGFloat(max(0, min(1, level ?? 0)))
    }

    private var displayValue: String {
        level.map { "\(Int(($0 * 100).rounded()))%" } ?? title
    }

    private var symbolColor: Color {
        isActive ? color : color.opacity(0.85)
    }

    private var valueColor: Color {
        isActive ? color : color.opacity(0.9)
    }

    private var backgroundFillColor: Color {
        color.opacity(isActive ? 0.16 : 0.08)
    }

    private var borderColor: Color {
        color.opacity(isActive ? 0.95 : 0.36)
    }

    private var borderWidth: CGFloat {
        isActive ? 1.4 : 0.85
    }

    private var fillGradient: LinearGradient {
        LinearGradient(
            colors: [color.opacity(isActive ? 0.96 : 0.65), Color.white.opacity(isActive ? 0.45 : 0.2)],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    private var highlightOpacity: Double {
        isActive ? 0.45 : 0.22
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(symbolColor)
            sliderTrack
                .frame(width: 14)
            Text(displayValue)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(valueColor)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardShape.fill(backgroundFillColor))
        .overlay(cardShape.strokeBorder(borderColor, lineWidth: borderWidth))
    }

    @ViewBuilder
    private var sliderTrack: some View {
        GeometryReader { geo in
            let fillHeight = max(0, geo.size.height * clampedFraction)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(color.opacity(0.16))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                sliderFill(height: fillHeight)
            }
        }
    }

    @ViewBuilder
    private func sliderFill(height: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(fillGradient)
            Capsule()
                .fill(Color.white.opacity(highlightOpacity))
                .frame(width: 3)
                .padding(.leading, 2)
                .padding(.vertical, 2)
        }
        .frame(height: height)
    }
}

private struct MinimalHUDView: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings
    let edge: ContextualEdge
    let isFallback: Bool

    var body: some View {
        Group {
            if isFallback {
                fallbackPill
            } else {
                switch edge {
                case .left:
                    leftBrightnessPill
                case .right:
                    rightVolumePill
                case .top:
                    topActionPill
                case .bottom:
                    bottomMediaPill
                case .centerFallback:
                    fallbackPill
                }
            }
        }
    }

    // MARK: - Left Vertical Brightness Pill (74x148)

    private var leftBrightnessPill: some View {
        let level = router.brightnessLevel
        let isExternal = router.brightnessTarget == .external
        let percentText = level.map { "\(Int(($0 * 100).rounded()))%" } ?? router.brightnessTarget.rawValue

        return minimalGlassShell(
            cornerRadius: 24,
            tint: .yellow,
            width: 74,
            height: 148
        ) {
            VStack(spacing: 7) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.yellow)

                verticalGlassBar(fraction: CGFloat(level ?? 0), color: .yellow)
                    .frame(width: 14)

                VStack(spacing: 2) {
                    Text(percentText)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.yellow)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if isExternal || router.fineControl {
                        HStack(spacing: 3) {
                            if isExternal {
                                Text("External")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            if router.fineControl {
                                fineBadge
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Right Vertical Volume Pill (74x148)

    private var rightVolumePill: some View {
        let level = router.isMuted ? 0 : router.volumeLevel
        let symbol: String = {
            if router.isMuted { return "speaker.slash.fill" }
            let v = router.volumeLevel ?? 0.5
            if v <= 0.005 { return "speaker.fill" }
            if v < 0.34 { return "speaker.wave.1.fill" }
            if v < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()
        let text = router.isMuted ? "Muted" : (router.volumeLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "VOL")

        return minimalGlassShell(
            cornerRadius: 24,
            tint: router.isMuted ? .secondary : .cyan,
            width: 74,
            height: 148
        ) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(router.isMuted ? Color.secondary : Color.cyan)

                verticalGlassBar(fraction: CGFloat(level ?? 0), color: router.isMuted ? Color.secondary : Color.cyan)
                    .frame(width: 14)

                VStack(spacing: 2) {
                    Text(text)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(router.isMuted ? Color.white.opacity(0.85) : Color.cyan)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if router.fineControl {
                        fineBadge
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Top Horizontal Action Pill (260x44)

    private var topActionPill: some View {
        let activeIndex = router.flashedButtonIndex ?? router.hoveredButtonIndex
        let button: TopButtonConfig? = activeIndex.flatMap { idx in
            settings.topButtons.indices.contains(idx) ? settings.topButtons[idx] : nil
        }

        let symbol: String = {
            if let btn = button {
                if btn.action == .mute {
                    return router.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
                }
                return btn.action.systemImage
            }
            return "sparkles"
        }()

        let text: String = {
            if let msg = router.statusMessage {
                return msg
            }
            if let btn = button {
                let trimmed = btn.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = trimmed.isEmpty ? btn.action.defaultLabel : trimmed
                return router.flashedButtonIndex != nil ? label : "Release: \(label)"
            }
            return "Top Action"
        }()

        return minimalGlassShell(
            cornerRadius: 22,
            tint: .orange,
            width: 260,
            height: 44
        ) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if router.fineControl {
                    fineBadge
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Bottom Horizontal Media Pill (296x46)

    private var bottomMediaPill: some View {
        let isBackward = router.bottomDirection < 0
            || router.bottomArmedDirection < 0
            || (router.bottomDirection == 0 && router.bottomHoverSide < 0)
        let icon = isBackward ? "backward.fill" : "forward.fill"

        let text: String = {
            if let pulse = router.bottomPulseText {
                return pulse
            }
            if router.bottomArmedDirection > 0 {
                return "Release for Next ⏭"
            }
            if router.bottomArmedDirection < 0 {
                return "Release for Prev ⏮"
            }
            if router.bottomHoverSide < 0 {
                return settings.doubleTapToSeek ? "2× Tap: −5s · Swipe: Prev" : "Tap: −5s · Swipe: Prev"
            }
            if router.bottomHoverSide > 0 {
                return settings.doubleTapToSeek ? "2× Tap: +5s · Swipe: Next" : "Tap: +5s · Swipe: Next"
            }
            return settings.doubleTapToSeek ? "2× Tap ±5s · Swipe" : "Tap ±5s · Swipe"
        }()

        return minimalGlassShell(
            cornerRadius: 23,
            tint: .green,
            width: 296,
            height: 46
        ) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.green)
                Text(text)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                if router.fineControl {
                    fineBadge
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Compact Neutral / Cancelled Fallback Pill (220x44)

    private var fallbackPill: some View {
        let isCancelled = router.cancelledMessage != nil
        let tint: Color = isCancelled ? .red : .white.opacity(0.45)

        return minimalGlassShell(
            cornerRadius: 22,
            tint: tint,
            width: 220,
            height: 44
        ) {
            HStack(spacing: 8) {
                if let cancelled = router.cancelledMessage {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.95))
                    Text(cancelled)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.95))
                        .lineLimit(1)
                } else if router.isPassthrough {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("Passthrough")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineLimit(1)
                } else {
                    Circle()
                        .fill(Color.green.opacity(0.85))
                        .frame(width: 7, height: 7)
                    Text("PadFlow Active")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    // MARK: - Shared Minimal Liquid Glass Helpers

    private var fineBadge: some View {
        Text("×4")
            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.white.opacity(0.22)))
            .foregroundStyle(.white)
    }

    private func verticalGlassBar(fraction: CGFloat, color: Color) -> some View {
        let clamped = max(0, min(1, fraction))
        return GeometryReader { geo in
            let fillHeight = max(clamped > 0 ? 10 : 0, geo.size.height * clamped)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(color.opacity(0.18))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    )

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.95), Color.white.opacity(0.55)],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                    Capsule()
                        .fill(Color.white.opacity(0.45))
                        .frame(width: 3)
                        .padding(.leading, 2)
                        .padding(.vertical, 2)
                }
                .frame(height: fillHeight)
            }
        }
    }

    @ViewBuilder
    private func minimalGlassShell<Content: View>(
        cornerRadius: CGFloat,
        tint: Color,
        width: CGFloat,
        height: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let rim = LinearGradient(
            colors: [
                Color.white.opacity(0.42),
                tint.opacity(0.35),
                Color.white.opacity(0.14),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        let inner = content()
            .frame(width: width, height: height)

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 6) {
                inner
                    .glassEffect(.regular.tint(tint.opacity(0.24)), in: shape)
                    .overlay(shape.strokeBorder(rim, lineWidth: 0.85))
            }
        } else {
            inner
                .background(shape.fill(tint.opacity(0.12)))
                .overlay(shape.strokeBorder(rim, lineWidth: 1.0))
        }
    }
}
