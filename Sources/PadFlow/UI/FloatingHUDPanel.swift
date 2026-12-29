import AppKit
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Borderless, non-activating glass HUD panel shown during active edge interactions.
@MainActor
final class FloatingHUDPanel {
    static let shared = FloatingHUDPanel()

    private var panel: NonActivatingHUDPanel?
    private var hostingView: NSHostingView<HUDRootView>?
    private var currentMode: HUDMode = .full

    private init() {}

    func show(mode: HUDMode) {
        guard mode != .hidden else {
            hide()
            return
        }
        let targetSize = size(for: mode)
        if panel == nil {
            createPanel(size: targetSize)
        }
        currentMode = mode
        hostingView?.rootView = HUDRootView(router: ZoneRouter.shared, settings: PadSettings.shared, mode: mode)
        positionPanel(size: targetSize)
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func size(for mode: HUDMode) -> NSSize {
        switch mode {
        case .full: return NSSize(width: 548, height: 278)
        case .minimal: return NSSize(width: 280, height: 48)
        case .hidden: return .zero
        }
    }

    private func createPanel(size: NSSize) {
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
        p.hasShadow = true
        p.hidesOnDeactivate = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: HUDRootView(router: ZoneRouter.shared, settings: PadSettings.shared, mode: currentMode))
        hosting.frame = effect.bounds
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)

        p.contentView = effect
        panel = p
        hostingView = hosting
    }

    private func positionPanel(size: NSSize) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let screen else { return }

        let visible = screen.visibleFrame
        let rawX = visible.midX - size.width * 0.5
        let rawY = visible.minY + 28
        let clampedX = max(visible.minX + 12, min(rawX, visible.maxX - size.width - 12))
        let clampedY = max(visible.minY + 12, min(rawY, visible.maxY - size.height - 12))
        panel.setFrame(NSRect(x: clampedX, y: clampedY, width: size.width, height: size.height), display: true)
    }
}

private struct HUDRootView: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings
    let mode: HUDMode

    var body: some View {
        switch mode {
        case .full:
            FullPadMapView(router: router, settings: settings)
        case .minimal:
            MinimalHUDView(router: router, settings: settings)
        case .hidden:
            EmptyView()
        }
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

    var body: some View {
        VStack(spacing: 8) {
            // Orange Top Row: 5 equal buttons with full clean labels
            HStack(spacing: 6) {
                ForEach(settings.topButtons) { btn in
                    let isFlashed = router.flashedButtonIndex == btn.index
                    let isHovered = router.hoveredButtonIndex == btn.index
                    let isHighlighted = isFlashed || isHovered
                    VStack(spacing: 3) {
                        Image(systemName: iconName(for: btn))
                            .font(.system(size: 13, weight: .semibold))
                        Text(displayLabel(for: btn))
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(isHighlighted ? Color.black : Color.orange.opacity(0.95))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isFlashed ? Color.orange : (isHovered ? Color.orange.opacity(0.82) : Color.orange.opacity(0.18)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isFlashed ? Color.white.opacity(0.9) : Color.orange.opacity(isHighlighted ? 1.0 : 0.45), lineWidth: isHighlighted ? 1.5 : 1)
                    )
                }
            }
            .frame(height: 48)

            // Middle: Yellow Left Slider | Center Status | Cyan Right Slider
            HStack(spacing: 8) {
                VerticalSliderHUD(
                    title: "BRT",
                    symbol: "sun.max.fill",
                    color: .yellow,
                    level: router.brightnessLevel,
                    subtitle: router.brightnessIsPreview ? "Lift to apply" : router.brightnessTarget.rawValue,
                    isActive: router.activeZone == .leftBrightness,
                    isPreview: router.brightnessIsPreview
                )
                .frame(width: 68)

                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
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

                VerticalSliderHUD(
                    title: "VOL",
                    symbol: router.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    color: .cyan,
                    level: (router.isMuted && !router.volumeIsPreview) ? 0 : router.volumeLevel,
                    subtitle: router.volumeIsPreview ? "Lift to apply" : (router.isMuted ? "Muted" : nil),
                    isActive: router.activeZone == .rightVolume,
                    isPreview: router.volumeIsPreview
                )
                .frame(width: 68)
            }
            .frame(maxHeight: .infinity)

            // Green Bottom Edge: Split left (<<) / right (>>) feedback for BOTH Tap and Drag
            BottomMediaBarHUD(router: router, settings: settings)
                .frame(height: 36)
        }
        .padding(12)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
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
            let label = displayLabel(for: settings.topButtons[hoverIdx])
            Text("Release: \(label)")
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
            VStack(spacing: 2) {
                Text(brightnessHeadline)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.yellow)
                Text(router.brightnessIsPreview ? "Release to apply · veer right to cancel" : "Veer right to cancel & revert")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
        } else if router.activeZone == .rightVolume {
            VStack(spacing: 2) {
                Text(volumeHeadline)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.cyan)
                Text(router.volumeIsPreview ? "Release to apply · veer left to cancel" : "Veer left to cancel & revert")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
        } else if router.activeZone == .bottomMedia || router.bottomPulseText != nil {
            let tapHint = settings.doubleTapToSeek ? "2× Tap: ±5s" : "Tap: ±5s"
            let hint: String = {
                if let p = router.bottomPulseText { return p }
                if router.bottomHoverSide < 0 {
                    return "\(settings.doubleTapToSeek ? "2× Tap: −5s" : "Tap: −5s")  ·  Swipe: Prev"
                }
                if router.bottomHoverSide > 0 {
                    return "\(settings.doubleTapToSeek ? "2× Tap: +5s" : "Tap: +5s")  ·  Swipe: Next"
                }
                return "\(tapHint)  ·  Swipe: Prev / Next"
            }()
            VStack(spacing: 2) {
                Text(hint)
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
        } else {
            Text("Applies on lift · veer off edge to cancel")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    private var brightnessHeadline: String {
        if let lvl = router.brightnessLevel {
            return "Brightness \(Int((lvl * 100).rounded()))%"
        }
        return "Brightness (\(router.brightnessTarget.rawValue))"
    }

    private var volumeHeadline: String {
        if router.isMuted && !router.volumeIsPreview { return "Volume Muted" }
        if let lvl = router.volumeLevel {
            let suffix = router.isMuted ? " (Muted)" : ""
            return "Volume \(Int((lvl * 100).rounded()))%\(suffix)"
        }
        return "Volume"
    }
}

private struct BottomMediaBarHUD: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings

    var body: some View {
        let leftFired = router.bottomDirection < 0
        let rightFired = router.bottomDirection > 0
        let leftHover = router.bottomDirection == 0 && router.activeZone == .bottomMedia && router.bottomHoverSide < 0
        let rightHover = router.bottomDirection == 0 && router.activeZone == .bottomMedia && router.bottomHoverSide > 0
        let anyActive = leftFired || rightFired || leftHover || rightHover

        ZStack {
            HStack(spacing: 4) {
                // Left half (<<)
                HStack(spacing: 6) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("−5s / ⏮")
                        .font(.system(size: 10, weight: .semibold))
                    Spacer()
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(leftFired ? Color.black : (leftHover ? Color.white : Color.green))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(leftFired ? Color.green : (leftHover ? Color.green.opacity(0.45) : Color.green.opacity(0.14)))
                )

                // Right half (>>)
                HStack(spacing: 6) {
                    Spacer()
                    Text("+5s / ⏭")
                        .font(.system(size: 10, weight: .semibold))
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11, weight: .bold))
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(rightFired ? Color.black : (rightHover ? Color.white : Color.green))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(rightFired ? Color.green : (rightHover ? Color.green.opacity(0.45) : Color.green.opacity(0.14)))
                )
            }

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
                Text(settings.doubleTapToSeek ? "2× Tap: ±5s  ·  Swipe: Prev / Next" : "Tap: ±5s  ·  Swipe: Prev / Next")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.green.opacity(anyActive ? 0.95 : 0.78))
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.green.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.green.opacity(anyActive ? 0.95 : 0.45), lineWidth: anyActive ? 1.5 : 1)
        )
    }
}

private struct VerticalSliderHUD: View {
    let title: String
    let symbol: String
    let color: Color
    let level: Float?
    let subtitle: String?
    let isActive: Bool
    var isPreview = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? color : color.opacity(0.85))
            GeometryReader { geo in
                let fraction = CGFloat(max(0, min(1, level ?? 0)))
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(color.opacity(0.16))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(color.opacity(isPreview ? 0.72 : (isActive ? 0.92 : 0.55)))
                        .frame(height: geo.size.height * fraction)
                }
            }
            .frame(width: 14)
            Text(level.map { "\(Int(($0 * 100).rounded()))%" } ?? title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(isActive ? color : color.opacity(0.9))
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
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color.opacity(isActive ? 0.16 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    color.opacity(isActive ? 0.95 : 0.35),
                    style: isPreview ? StrokeStyle(lineWidth: 1.5, dash: [4, 2]) : StrokeStyle(lineWidth: isActive ? 1.5 : 1)
                )
        )
    }
}

private struct MinimalHUDView: View {
    @ObservedObject var router: ZoneRouter
    @ObservedObject var settings: PadSettings

    var body: some View {
        HStack(spacing: 10) {
            content
            if router.fineControl {
                Text("×4")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.2)))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var content: some View {
        if let cancelled = router.cancelledMessage {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(Color.red.opacity(0.92))
            Text(cancelled)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.red.opacity(0.92))
        } else if let idx = router.flashedButtonIndex ?? router.hoveredButtonIndex,
                  settings.topButtons.indices.contains(idx) {
            let btn = settings.topButtons[idx]
            let label = btn.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? btn.action.defaultLabel : btn.label
            Image(systemName: btn.action.systemImage).foregroundStyle(.orange)
            Text(router.flashedButtonIndex != nil ? label : "Release: \(label)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        } else if let msg = router.statusMessage {
            Text(msg)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        } else if router.activeZone == .leftBrightness {
            Image(systemName: "sun.max.fill").foregroundStyle(.yellow)
            Text(router.brightnessLevel.map {
                let pct = "\(Int(($0 * 100).rounded()))%"
                return router.brightnessIsPreview ? "\(pct) · lift" : pct
            } ?? router.brightnessTarget.rawValue)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.yellow)
        } else if router.activeZone == .rightVolume {
            Image(systemName: router.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").foregroundStyle(.cyan)
            Text(router.isMuted && !router.volumeIsPreview ? "Muted" : (router.volumeLevel.map {
                let pct = "\(Int(($0 * 100).rounded()))%"
                return router.volumeIsPreview ? "\(pct) · lift" : pct
            } ?? "Volume"))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.cyan)
        } else if router.activeZone == .bottomMedia || router.bottomPulseText != nil {
            Image(systemName: router.bottomDirection < 0 ? "backward.fill" : "forward.fill").foregroundStyle(.green)
            Text(router.bottomPulseText ?? (settings.doubleTapToSeek ? "2× Tap ±5s · Swipe" : "Tap ±5s · Swipe"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else if router.isPassthrough {
            Text("Passthrough").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
        } else {
            Circle().fill(Color.white.opacity(0.65)).frame(width: 7, height: 7)
            Text("PadFlow Active").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
        }
    }
}
