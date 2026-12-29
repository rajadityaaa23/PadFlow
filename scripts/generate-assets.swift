#!/usr/bin/env swift
// =============================================================================
// DEV-ONLY / LEGACY ASSET GENERATOR
// =============================================================================
// This script was used during initial development to generate `Assets/` brand
// icons (`PadFlow.icns`, `MenuBarIconTemplate.pdf`, `PadFlowLogo.png`) and
// legacy synthetic `docs/images/*` diagrams/mockups whose UI labels and
// defaults predate `v1.0.0` (e.g., stale popover labels and HUD defaults).
//
// WARNING: Do NOT run this script to generate fake UI previews or synthetic
// screenshots for documentation. It is intentionally unlinked from `README.md`.
// Uses only Foundation, AppKit, CoreGraphics, CoreText, and ImageIO.
// =============================================================================

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Root Resolution

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot: URL = {
    let dir = scriptURL.deletingLastPathComponent()
    if dir.lastPathComponent == "scripts" {
        return dir.deletingLastPathComponent()
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
}()

let assetsDir = repoRoot.appendingPathComponent("Assets", isDirectory: true)
let iconsetDir = assetsDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let docsImagesDir = repoRoot.appendingPathComponent("docs/images", isDirectory: true)

try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: docsImagesDir, withIntermediateDirectories: true)

// MARK: - Palette

enum Palette {
    static let bgDeep = NSColor(srgbRed: 0.035, green: 0.043, blue: 0.071, alpha: 1.0)
    static let bgMid = NSColor(srgbRed: 0.063, green: 0.078, blue: 0.125, alpha: 1.0)
    static let cardGlass = NSColor(srgbRed: 0.105, green: 0.125, blue: 0.195, alpha: 0.72)
    static let cardGlassDark = NSColor(srgbRed: 0.065, green: 0.078, blue: 0.125, alpha: 0.86)
    static let borderLight = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.18)
    static let borderSubtle = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.10)

    static let textPrimary = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
    static let textSecondary = NSColor(srgbRed: 0.68, green: 0.73, blue: 0.84, alpha: 1.0)
    static let textMuted = NSColor(srgbRed: 0.48, green: 0.53, blue: 0.65, alpha: 1.0)

    static let orange = NSColor(srgbRed: 1.00, green: 0.54, blue: 0.17, alpha: 1.0)      // Top buttons
    static let orangeBright = NSColor(srgbRed: 1.00, green: 0.72, blue: 0.30, alpha: 1.0)
    static let yellow = NSColor(srgbRed: 0.99, green: 0.82, blue: 0.22, alpha: 1.0)      // Left brightness
    static let yellowBright = NSColor(srgbRed: 1.00, green: 0.91, blue: 0.48, alpha: 1.0)
    static let cyan = NSColor(srgbRed: 0.13, green: 0.83, blue: 0.93, alpha: 1.0)        // Right volume
    static let cyanBright = NSColor(srgbRed: 0.48, green: 0.93, blue: 0.99, alpha: 1.0)
    static let green = NSColor(srgbRed: 0.16, green: 0.82, blue: 0.44, alpha: 1.0)       // Bottom media
    static let greenBright = NSColor(srgbRed: 0.36, green: 0.93, blue: 0.58, alpha: 1.0)
    static let red = NSColor(srgbRed: 0.96, green: 0.34, blue: 0.36, alpha: 1.0)
    static let indigo = NSColor(srgbRed: 0.42, green: 0.47, blue: 0.98, alpha: 1.0)
}

// MARK: - CoreGraphics Top-Down Helpers

func makeBitmapContext(width: Int, height: Int) -> CGContext {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    // Flip to top-down coordinate space
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

func savePNG(_ ctx: CGContext, to url: URL) throws {
    guard let cgImage = ctx.makeImage() else {
        throw NSError(domain: "AssetGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage for \(url.path)"])
    }
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "AssetGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination \(url.path)"])
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "AssetGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG \(url.path)"])
    }
}

func withNSGraphics(_ ctx: CGContext, flipped: Bool = true, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: flipped)
    NSGraphicsContext.current = nsCtx
    body()
    NSGraphicsContext.restoreGraphicsState()
}

func squirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    // Continuous Apple-like superellipse-blended rounded rectangle using NSBezierPath / CGPath
    let r = min(radius, min(rect.width, rect.height) * 0.48)
    let path = CGMutablePath()
    let x0 = rect.minX, x1 = rect.maxX
    let y0 = rect.minY, y1 = rect.maxY
    let k: CGFloat = 0.55228475 // standard cubic circle handle; boost corner reach for smoother squircle
    let c = r * 1.18
    let handle = r * (1.0 - k) * 0.88

    path.move(to: CGPoint(x: x0 + c, y: y0))
    path.addLine(to: CGPoint(x: x1 - c, y: y0))
    path.addCurve(
        to: CGPoint(x: x1, y: y0 + c),
        control1: CGPoint(x: x1 - handle, y: y0),
        control2: CGPoint(x: x1, y: y0 + handle)
    )
    path.addLine(to: CGPoint(x: x1, y: y1 - c))
    path.addCurve(
        to: CGPoint(x: x1 - c, y: y1),
        control1: CGPoint(x: x1, y: y1 - handle),
        control2: CGPoint(x: x1 - handle, y: y1)
    )
    path.addLine(to: CGPoint(x: x0 + c, y: y1))
    path.addCurve(
        to: CGPoint(x: x0, y: y1 - c),
        control1: CGPoint(x: x0 + handle, y: y1),
        control2: CGPoint(x: x0, y: y1 - handle)
    )
    path.addLine(to: CGPoint(x: x0, y: y0 + c))
    path.addCurve(
        to: CGPoint(x: x0 + c, y: y0),
        control1: CGPoint(x: x0, y: y0 + handle),
        control2: CGPoint(x: x0 + handle, y: y0)
    )
    path.closeSubpath()
    return path
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let r = min(radius, min(rect.width, rect.height) * 0.5)
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func fillLinearGradient(_ ctx: CGContext, path: CGPath, colors: [NSColor], locations: [CGFloat], start: CGPoint, end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let cgColors = colors.map { $0.cgColor } as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: cgColors, locations: locations)!
    ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func drawRadialGlow(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: NSColor, alpha: CGFloat) {
    ctx.saveGState()
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let c0 = color.withAlphaComponent(alpha).cgColor
    let c1 = color.withAlphaComponent(0.0).cgColor
    let grad = CGGradient(colorsSpace: cs, colors: [c0, c1] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
}

func drawGlassCard(_ ctx: CGContext, rect: CGRect, radius: CGFloat, tint: NSColor? = nil, fillAlpha: CGFloat = 0.72) {
    let path = roundedRectPath(rect, radius: radius)

    // Soft shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(Palette.cardGlassDark.withAlphaComponent(fillAlpha).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Base frosted gradient
    let baseTop = (tint ?? NSColor(srgbRed: 0.16, green: 0.19, blue: 0.29, alpha: 1.0)).withAlphaComponent(tint == nil ? 0.45 : 0.18)
    let baseBot = NSColor(srgbRed: 0.06, green: 0.075, blue: 0.125, alpha: 0.88)
    fillLinearGradient(
        ctx,
        path: path,
        colors: [baseTop, baseBot],
        locations: [0, 1],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.minX, y: rect.maxY)
    )

    // Top-left Liquid Glass specular sheen
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let sheenRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.42)
    let sheenPath = roundedRectPath(sheenRect, radius: radius)
    fillLinearGradient(
        ctx,
        path: sheenPath,
        colors: [NSColor.white.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.0)],
        locations: [0, 1],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.38)
    )
    ctx.restoreGState()

    // Crisp specular border
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(1.25)
    ctx.setStrokeColor((tint ?? NSColor.white).withAlphaComponent(tint == nil ? 0.17 : 0.35).cgColor)
    ctx.strokePath()
    ctx.restoreGState()
}

func drawText(
    _ ctx: CGContext,
    _ text: String,
    in rect: CGRect,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = Palette.textPrimary,
    align: NSTextAlignment = .left,
    mono: Bool = false,
    lineSpacing: CGFloat = 2
) {
    withNSGraphics(ctx, flipped: true) {
        let font: NSFont = mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    }
}

func drawCenteredText(
    _ ctx: CGContext,
    _ text: String,
    center: CGPoint,
    maxWidth: CGFloat,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = Palette.textPrimary,
    mono: Bool = false
) {
    let font: NSFont = mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style
    ]
    let bounds = (text as NSString).boundingRect(
        with: CGSize(width: maxWidth, height: 400),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: attrs
    )
    let rect = CGRect(
        x: center.x - maxWidth * 0.5,
        y: center.y - bounds.height * 0.5,
        width: maxWidth,
        height: bounds.height + 4
    )
    withNSGraphics(ctx, flipped: true) {
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    }
}

func drawPillBadge(
    _ ctx: CGContext,
    text: String,
    origin: CGPoint,
    height: CGFloat,
    horizontalPadding: CGFloat = 16,
    fontSize: CGFloat = 14,
    weight: NSFont.Weight = .semibold,
    tint: NSColor = .white,
    fillAlpha: CGFloat = 0.12,
    borderAlpha: CGFloat = 0.28,
    textColor: NSColor = Palette.textPrimary,
    mono: Bool = false
) -> CGFloat {
    let font: NSFont = mono
        ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: weight)
        : NSFont.systemFont(ofSize: fontSize, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    let textSize = (text as NSString).size(withAttributes: attrs)
    let w = ceil(textSize.width + horizontalPadding * 2)
    let rect = CGRect(x: origin.x, y: origin.y, width: w, height: height)
    let path = roundedRectPath(rect, radius: height * 0.5)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(tint.withAlphaComponent(fillAlpha).cgColor)
    ctx.fillPath()
    ctx.addPath(path)
    ctx.setLineWidth(1.1)
    ctx.setStrokeColor(tint.withAlphaComponent(borderAlpha).cgColor)
    ctx.strokePath()
    ctx.restoreGState()
    drawCenteredText(
        ctx,
        text,
        center: CGPoint(x: rect.midX, y: rect.midY),
        maxWidth: w,
        size: fontSize,
        weight: weight,
        color: textColor,
        mono: mono
    )
    return w
}

func drawSFSymbol(_ ctx: CGContext, name: String, center: CGPoint, pointSize: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor) {
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
    let imgSize = img.size
    let rect = CGRect(x: center.x - imgSize.width * 0.5, y: center.y - imgSize.height * 0.5, width: imgSize.width, height: imgSize.height)
    withNSGraphics(ctx, flipped: true) {
        let tinted = NSImage(size: imgSize, flipped: false) { drawRect in
            img.draw(in: drawRect)
            color.set()
            drawRect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
    }
}

// MARK: - 1. Brand Logo Renderer (Squircle + 4-Edge Glow + Flow Wave)

func drawPadFlowIcon(_ ctx: CGContext, canvasSize: CGFloat, includeShadow: Bool = true, iconGridPadding: Bool = true) {
    let s = canvasSize
    let pad = iconGridPadding ? s * 0.0976 : s * 0.04
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let cornerRadius = rect.width * 0.223
    let outerPath = squirclePath(in: rect, radius: cornerRadius)

    // Drop shadow for macOS icon depth
    if includeShadow {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: s * 0.018),
            blur: s * 0.042,
            color: NSColor.black.withAlphaComponent(0.55).cgColor
        )
        ctx.addPath(outerPath)
        ctx.setFillColor(NSColor(srgbRed: 0.04, green: 0.05, blue: 0.09, alpha: 1.0).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Obsidian base gradient
    fillLinearGradient(
        ctx,
        path: outerPath,
        colors: [
            NSColor(srgbRed: 0.115, green: 0.135, blue: 0.215, alpha: 1.0),
            NSColor(srgbRed: 0.055, green: 0.068, blue: 0.115, alpha: 1.0),
            NSColor(srgbRed: 0.032, green: 0.038, blue: 0.065, alpha: 1.0)
        ],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY)
    )

    // Ambient internal glows clipped to outer squircle
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    drawRadialGlow(ctx, center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.10), radius: rect.width * 0.45, color: Palette.orange, alpha: 0.30)
    drawRadialGlow(ctx, center: CGPoint(x: rect.minX + rect.width * 0.10, y: rect.midY), radius: rect.width * 0.40, color: Palette.yellow, alpha: 0.26)
    drawRadialGlow(ctx, center: CGPoint(x: rect.maxX - rect.width * 0.10, y: rect.midY), radius: rect.width * 0.42, color: Palette.cyan, alpha: 0.30)
    drawRadialGlow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.10), radius: rect.width * 0.42, color: Palette.green, alpha: 0.26)

    // Inner trackpad glass deck
    let deckInset = rect.width * 0.082
    let deckRect = rect.insetBy(dx: deckInset, dy: deckInset)
    let deckPath = squirclePath(in: deckRect, radius: deckRect.width * 0.185)
    fillLinearGradient(
        ctx,
        path: deckPath,
        colors: [
            NSColor(srgbRed: 0.070, green: 0.085, blue: 0.135, alpha: 0.94),
            NSColor(srgbRed: 0.030, green: 0.036, blue: 0.062, alpha: 0.96)
        ],
        locations: [0, 1],
        start: CGPoint(x: deckRect.minX, y: deckRect.minY),
        end: CGPoint(x: deckRect.maxX, y: deckRect.maxY)
    )
    ctx.addPath(deckPath)
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.11).cgColor)
    ctx.strokePath()

    // Top-left Liquid Glass specular sheen
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()
    let glassSheenPath = CGMutablePath()
    glassSheenPath.move(to: CGPoint(x: rect.minX, y: rect.minY))
    glassSheenPath.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    glassSheenPath.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.32))
    glassSheenPath.addQuadCurve(
        to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.56),
        control: CGPoint(x: rect.midX * 0.88, y: rect.minY + rect.height * 0.25)
    )
    glassSheenPath.closeSubpath()
    fillLinearGradient(
        ctx,
        path: glassSheenPath,
        colors: [NSColor.white.withAlphaComponent(0.16), NSColor.white.withAlphaComponent(0.0)],
        locations: [0, 1],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.minX + rect.width * 0.45, y: rect.minY + rect.height * 0.48)
    )
    ctx.restoreGState()

    // 4-Edge Glowing Accents inside the bezel
    let edgeThickness = max(2.0, rect.width * 0.068)
    let edgeMargin = rect.width * 0.125
    let topSpan = rect.width * 0.52
    let sideSpan = rect.height * 0.46
    let botSpan = rect.width * 0.50

    func drawGlowingBar(_ barRect: CGRect, c0: NSColor, c1: NSColor, vertical: Bool) {
        let r = min(barRect.width, barRect.height) * 0.5
        let barPath = roundedRectPath(barRect, radius: r)

        // Outer halo
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: max(2.0, rect.width * 0.055), color: c0.withAlphaComponent(0.85).cgColor)
        ctx.addPath(barPath)
        ctx.setFillColor(c0.withAlphaComponent(0.95).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Crisp gradient core
        fillLinearGradient(
            ctx,
            path: barPath,
            colors: [c0, c1],
            locations: [0, 1],
            start: CGPoint(x: barRect.minX, y: barRect.minY),
            end: vertical ? CGPoint(x: barRect.minX, y: barRect.maxY) : CGPoint(x: barRect.maxX, y: barRect.minY)
        )

        // Specular center line
        let inner = barRect.insetBy(dx: vertical ? barRect.width * 0.28 : barRect.width * 0.06, dy: vertical ? barRect.height * 0.06 : barRect.height * 0.28)
        if inner.width > 0.5 && inner.height > 0.5 {
            ctx.saveGState()
            ctx.addPath(roundedRectPath(inner, radius: min(inner.width, inner.height) * 0.5))
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.32).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    // Top Edge — Orange (5 buttons accent)
    let topBar = CGRect(x: rect.midX - topSpan * 0.5, y: rect.minY + edgeMargin - edgeThickness * 0.5, width: topSpan, height: edgeThickness)
    drawGlowingBar(topBar, c0: Palette.orange, c1: Palette.orangeBright, vertical: false)

    // Left Edge — Yellow (Brightness)
    let leftBar = CGRect(x: rect.minX + edgeMargin - edgeThickness * 0.5, y: rect.midY - sideSpan * 0.5, width: edgeThickness, height: sideSpan)
    drawGlowingBar(leftBar, c0: Palette.yellowBright, c1: Palette.yellow, vertical: true)

    // Right Edge — Cyan (Volume)
    let rightBar = CGRect(x: rect.maxX - edgeMargin - edgeThickness * 0.5, y: rect.midY - sideSpan * 0.5, width: edgeThickness, height: sideSpan)
    drawGlowingBar(rightBar, c0: Palette.cyanBright, c1: Palette.cyan, vertical: true)

    // Bottom Edge — Green (Media Bar)
    let botBar = CGRect(x: rect.midX - botSpan * 0.5, y: rect.maxY - edgeMargin - edgeThickness * 0.5, width: botSpan, height: edgeThickness)
    drawGlowingBar(botBar, c0: Palette.green, c1: Palette.greenBright, vertical: false)

    // Center Flow Wave + Minimal Cursor / Touch Motif
    let cx = rect.midX
    let cy = rect.midY
    let waveW = rect.width * 0.42
    let waveH = rect.height * 0.14
    let strokeW = max(1.8, rect.width * 0.046)

    // Secondary soft ghost ribbon beneath
    let ghostWave = CGMutablePath()
    ghostWave.move(to: CGPoint(x: cx - waveW * 0.50, y: cy + waveH * 0.55))
    ghostWave.addCurve(
        to: CGPoint(x: cx + waveW * 0.50, y: cy - waveH * 0.15),
        control1: CGPoint(x: cx - waveW * 0.12, y: cy - waveH * 0.35),
        control2: CGPoint(x: cx + waveW * 0.14, y: cy + waveH * 0.85)
    )
    ctx.saveGState()
    ctx.addPath(ghostWave)
    ctx.setLineCap(.round)
    ctx.setLineWidth(strokeW * 0.72)
    ctx.setStrokeColor(Palette.cyan.withAlphaComponent(0.26).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // Primary luminous flow wave
    let flowWave = CGMutablePath()
    flowWave.move(to: CGPoint(x: cx - waveW * 0.54, y: cy + waveH * 0.28))
    flowWave.addCurve(
        to: CGPoint(x: cx + waveW * 0.48, y: cy - waveH * 0.42),
        control1: CGPoint(x: cx - waveW * 0.18, y: cy - waveH * 0.88),
        control2: CGPoint(x: cx + waveW * 0.12, y: cy + waveH * 0.65)
    )

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: max(1.5, rect.width * 0.04), color: Palette.cyanBright.withAlphaComponent(0.55).cgColor)
    let strokedWave = flowWave.copy(strokingWithWidth: strokeW, lineCap: .round, lineJoin: .round, miterLimit: 4)
    fillLinearGradient(
        ctx,
        path: strokedWave,
        colors: [Palette.yellowBright, NSColor.white, Palette.cyanBright],
        locations: [0.0, 0.48, 1.0],
        start: CGPoint(x: cx - waveW * 0.54, y: cy),
        end: CGPoint(x: cx + waveW * 0.48, y: cy)
    )
    ctx.restoreGState()

    // Crisp minimal cursor / touch crest node at top-right of flow wave
    let nodeCenter = CGPoint(x: cx + waveW * 0.48, y: cy - waveH * 0.42)
    let nodeR = max(1.5, rect.width * 0.036)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: rect.width * 0.04, color: NSColor.white.withAlphaComponent(0.9).cgColor)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: nodeCenter.x - nodeR, y: nodeCenter.y - nodeR, width: nodeR * 2, height: nodeR * 2))
    ctx.restoreGState()

    ctx.restoreGState() // End outerPath clip

    // Outer glass rim gradient stroke
    let rimStroke = outerPath.copy(strokingWithWidth: max(1.0, rect.width * 0.012), lineCap: .round, lineJoin: .round, miterLimit: 4)
    fillLinearGradient(
        ctx,
        path: rimStroke,
        colors: [
            NSColor.white.withAlphaComponent(0.42),
            NSColor.white.withAlphaComponent(0.10),
            NSColor.white.withAlphaComponent(0.20)
        ],
        locations: [0.0, 0.55, 1.0],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY)
    )
}

// Generate AppIcon.iconset + PadFlow.icns + PadFlowLogo.png + docs/images/padflow-logo.png
let iconSpecs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in iconSpecs {
    let ctx = makeBitmapContext(width: px, height: px)
    drawPadFlowIcon(ctx, canvasSize: CGFloat(px), includeShadow: px >= 64, iconGridPadding: true)
    try savePNG(ctx, to: iconsetDir.appendingPathComponent(filename))
}

let icnsURL = assetsDir.appendingPathComponent("PadFlow.icns")
let iconutilProc = Process()
iconutilProc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutilProc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try iconutilProc.run()
iconutilProc.waitUntilExit()
if iconutilProc.terminationStatus != 0 {
    throw NSError(domain: "AssetGen", code: 4, userInfo: [NSLocalizedDescriptionKey: "iconutil exited with status \(iconutilProc.terminationStatus)"])
}

// Assets/PadFlowLogo.png (256x256)
do {
    let ctx = makeBitmapContext(width: 256, height: 256)
    drawPadFlowIcon(ctx, canvasSize: 256, includeShadow: true, iconGridPadding: false)
    try savePNG(ctx, to: assetsDir.appendingPathComponent("PadFlowLogo.png"))
}

// docs/images/padflow-logo.png (1024x1024)
do {
    let ctx = makeBitmapContext(width: 1024, height: 1024)
    drawPadFlowIcon(ctx, canvasSize: 1024, includeShadow: true, iconGridPadding: true)
    try savePNG(ctx, to: docsImagesDir.appendingPathComponent("padflow-logo.png"))
}

// MARK: - 2. MenuBarIconTemplate.pdf (18x18 pt pure black monochrome vector PDF)

func generateMenuBarTemplatePDF(to url: URL) throws {
    var mediaBox = CGRect(x: 0, y: 0, width: 18, height: 18)
    guard let pdf = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
        throw NSError(domain: "AssetGen", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGPDFContext"])
    }
    pdf.beginPDFPage(nil)
    // Flip page to top-down for consistent coordinates
    pdf.translateBy(x: 0, y: 18)
    pdf.scaleBy(x: 1, y: -1)

    let black = CGColor(gray: 0.0, alpha: 1.0)
    pdf.setStrokeColor(black)
    pdf.setFillColor(black)

    // Crisp outer trackpad squircle outline (15.5 x 13.5 centered inside 18x18)
    let padRect = CGRect(x: 1.25, y: 2.25, width: 15.5, height: 13.5)
    let outer = roundedRectPath(padRect, radius: 3.1)
    pdf.addPath(outer)
    pdf.setLineWidth(1.3)
    pdf.strokePath()

    // 4 subtle inner edge indicator bars (top, left, right, bottom)
    let topTick = roundedRectPath(CGRect(x: 4.9, y: 3.85, width: 8.2, height: 1.05), radius: 0.525)
    let botTick = roundedRectPath(CGRect(x: 5.2, y: 13.10, width: 7.6, height: 1.05), radius: 0.525)
    let leftTick = roundedRectPath(CGRect(x: 2.85, y: 6.1, width: 1.05, height: 5.8), radius: 0.525)
    let rightTick = roundedRectPath(CGRect(x: 14.10, y: 6.1, width: 1.05, height: 5.8), radius: 0.525)

    for tick in [topTick, botTick, leftTick, rightTick] {
        pdf.addPath(tick)
        pdf.fillPath()
    }

    // Minimal center flow wave + focal node
    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: 5.3, y: 10.1))
    wave.addCurve(
        to: CGPoint(x: 12.2, y: 7.7),
        control1: CGPoint(x: 7.4, y: 6.6),
        control2: CGPoint(x: 9.8, y: 11.4)
    )
    pdf.addPath(wave)
    pdf.setLineCap(.round)
    pdf.setLineWidth(1.35)
    pdf.strokePath()

    pdf.fillEllipse(in: CGRect(x: 11.45, y: 6.95, width: 1.6, height: 1.6))

    pdf.endPDFPage()
    pdf.closePDF()
}

try generateMenuBarTemplatePDF(to: assetsDir.appendingPathComponent("MenuBarIconTemplate.pdf"))

// MARK: - 3. docs/images/padflow-logo.svg

let logoSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="bgGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#1D2237"/>
      <stop offset="52%" stop-color="#0E111D"/>
      <stop offset="100%" stop-color="#080A11"/>
    </linearGradient>
    <linearGradient id="deckGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#121623"/>
      <stop offset="100%" stop-color="#080A10"/>
    </linearGradient>
    <linearGradient id="sheenGrad" x1="0%" y1="0%" x2="65%" y2="75%">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.18"/>
      <stop offset="100%" stop-color="#FFFFFF" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="rimGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.44"/>
      <stop offset="55%" stop-color="#FFFFFF" stop-opacity="0.10"/>
      <stop offset="100%" stop-color="#FFFFFF" stop-opacity="0.22"/>
    </linearGradient>
    <linearGradient id="orangeBar" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#FF8A2B"/>
      <stop offset="100%" stop-color="#FFB84D"/>
    </linearGradient>
    <linearGradient id="yellowBar" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#FFE87A"/>
      <stop offset="100%" stop-color="#FCD138"/>
    </linearGradient>
    <linearGradient id="cyanBar" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#7AEFFF"/>
      <stop offset="100%" stop-color="#22D3EE"/>
    </linearGradient>
    <linearGradient id="greenBar" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#28D170"/>
      <stop offset="100%" stop-color="#5CEB94"/>
    </linearGradient>
    <linearGradient id="waveGrad" x1="0%" y1="50%" x2="100%" y2="50%">
      <stop offset="0%" stop-color="#FFE87A"/>
      <stop offset="48%" stop-color="#FFFFFF"/>
      <stop offset="100%" stop-color="#7AEFFF"/>
    </linearGradient>
    <radialGradient id="glowTop" cx="50%" cy="14%" r="42%">
      <stop offset="0%" stop-color="#FF8A2B" stop-opacity="0.28"/>
      <stop offset="100%" stop-color="#FF8A2B" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glowLeft" cx="14%" cy="50%" r="40%">
      <stop offset="0%" stop-color="#FCD138" stop-opacity="0.24"/>
      <stop offset="100%" stop-color="#FCD138" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glowRight" cx="86%" cy="50%" r="42%">
      <stop offset="0%" stop-color="#22D3EE" stop-opacity="0.28"/>
      <stop offset="100%" stop-color="#22D3EE" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glowBottom" cx="50%" cy="86%" r="42%">
      <stop offset="0%" stop-color="#28D170" stop-opacity="0.24"/>
      <stop offset="100%" stop-color="#28D170" stop-opacity="0"/>
    </radialGradient>
    <filter id="dropShadow" x="-15%" y="-15%" width="130%" height="135%">
      <feDropShadow dx="0" dy="18" stdDeviation="24" flood-color="#000000" flood-opacity="0.58"/>
    </filter>
    <filter id="neonGlow" x="-40%" y="-40%" width="180%" height="180%">
      <feGaussianBlur stdDeviation="16" result="blur"/>
      <feMerge>
        <feMergeNode in="blur"/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <clipPath id="squircleClip">
      <rect x="100" y="100" width="824" height="824" rx="185" ry="185"/>
    </clipPath>
  </defs>

  <g filter="url(#dropShadow)">
    <rect x="100" y="100" width="824" height="824" rx="185" ry="185" fill="url(#bgGrad)"/>
  </g>

  <g clip-path="url(#squircleClip)">
    <rect x="100" y="100" width="824" height="824" fill="url(#glowTop)"/>
    <rect x="100" y="100" width="824" height="824" fill="url(#glowLeft)"/>
    <rect x="100" y="100" width="824" height="824" fill="url(#glowRight)"/>
    <rect x="100" y="100" width="824" height="824" fill="url(#glowBottom)"/>

    <rect x="168" y="168" width="688" height="688" rx="136" ry="136" fill="url(#deckGrad)" stroke="#FFFFFF" stroke-opacity="0.11" stroke-width="4"/>

    <path d="M 100 100 L 924 100 L 924 364 Q 460 306 100 562 Z" fill="url(#sheenGrad)"/>

    <g filter="url(#neonGlow)">
      <rect x="298" y="175" width="428" height="56" rx="28" fill="url(#orangeBar)"/>
      <rect x="175" y="322" width="56" height="380" rx="28" fill="url(#yellowBar)"/>
      <rect x="793" y="322" width="56" height="380" rx="28" fill="url(#cyanBar)"/>
      <rect x="306" y="793" width="412" height="56" rx="28" fill="url(#greenBar)"/>
    </g>

    <path d="M 339 576 C 470 472 560 610 685 495" fill="none" stroke="#22D3EE" stroke-opacity="0.28" stroke-width="26" stroke-linecap="round"/>
    <path d="M 326 544 C 450 410 554 588 678 464" fill="none" stroke="url(#waveGrad)" stroke-width="38" stroke-linecap="round" filter="url(#neonGlow)"/>
    <circle cx="678" cy="464" r="30" fill="#FFFFFF" filter="url(#neonGlow)"/>
  </g>

  <rect x="100" y="100" width="824" height="824" rx="185" ry="185" fill="none" stroke="url(#rimGrad)" stroke-width="10"/>
</svg>
"""
try logoSVG.write(to: docsImagesDir.appendingPathComponent("padflow-logo.svg"), atomically: true, encoding: .utf8)

// MARK: - 4. docs/images/padflow-banner.png (1280x420)

do {
    let W = 1280, H = 420
    let ctx = makeBitmapContext(width: W, height: H)
    let fullRect = CGRect(x: 0, y: 0, width: W, height: H)

    // Dark obsidian liquid-glass backdrop
    fillLinearGradient(
        ctx,
        path: CGPath(rect: fullRect, transform: nil),
        colors: [
            NSColor(srgbRed: 0.032, green: 0.039, blue: 0.068, alpha: 1.0),
            NSColor(srgbRed: 0.058, green: 0.072, blue: 0.125, alpha: 1.0),
            NSColor(srgbRed: 0.036, green: 0.044, blue: 0.078, alpha: 1.0)
        ],
        locations: [0, 0.55, 1],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: CGFloat(W), y: CGFloat(H))
    )

    // Ambient 4-edge radial blooms behind logo and right corner
    drawRadialGlow(ctx, center: CGPoint(x: 230, y: 120), radius: 240, color: Palette.orange, alpha: 0.16)
    drawRadialGlow(ctx, center: CGPoint(x: 130, y: 230), radius: 230, color: Palette.yellow, alpha: 0.13)
    drawRadialGlow(ctx, center: CGPoint(x: 340, y: 240), radius: 260, color: Palette.cyan, alpha: 0.18)
    drawRadialGlow(ctx, center: CGPoint(x: 230, y: 340), radius: 220, color: Palette.green, alpha: 0.14)
    drawRadialGlow(ctx, center: CGPoint(x: 1120, y: 90), radius: 260, color: Palette.indigo, alpha: 0.14)

    // Subtle glass frame inset
    let frameRect = CGRect(x: 16, y: 16, width: CGFloat(W - 32), height: CGFloat(H - 32))
    let framePath = roundedRectPath(frameRect, radius: 26)
    ctx.saveGState()
    ctx.addPath(framePath)
    ctx.setLineWidth(1.2)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.11).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // Draw PadFlow icon on left
    ctx.saveGState()
    ctx.translateBy(x: 78, y: 65)
    drawPadFlowIcon(ctx, canvasSize: 290, includeShadow: true, iconGridPadding: false)
    ctx.restoreGState()

    // Title + Version pill
    let textX: CGFloat = 418
    drawText(ctx, "PadFlow", in: CGRect(x: textX, y: 78, width: 420, height: 84), size: 68, weight: .bold, color: Palette.textPrimary)
    _ = drawPillBadge(
        ctx,
        text: "v1.0.0",
        origin: CGPoint(x: textX + 294, y: 103),
        height: 32,
        horizontalPadding: 14,
        fontSize: 14,
        weight: .semibold,
        tint: Palette.cyan,
        fillAlpha: 0.16,
        borderAlpha: 0.45,
        textColor: Palette.cyanBright,
        mono: true
    )

    // Tagline
    drawText(
        ctx,
        "Turn every MacBook trackpad edge into an instant hardware control surface.",
        in: CGRect(x: textX, y: 168, width: 760, height: 74),
        size: 24,
        weight: .medium,
        color: Palette.textSecondary
    )

    // Feature badges row
    var badgeX = textX
    let badgeY: CGFloat = 252
    let badges: [(String, NSColor, NSColor)] = [
        ("macOS 14+ · Apple Silicon", Palette.cyan, Palette.textPrimary),
        ("100% Local · Zero Telemetry", Palette.green, Palette.textPrimary),
        ("Swift 6", Palette.orange, Palette.textPrimary),
        ("MIT License", NSColor.white, Palette.textSecondary)
    ]
    for (title, tint, tc) in badges {
        let w = drawPillBadge(
            ctx,
            text: title,
            origin: CGPoint(x: badgeX, y: badgeY),
            height: 34,
            horizontalPadding: 15,
            fontSize: 13.5,
            weight: .semibold,
            tint: tint,
            fillAlpha: 0.13,
            borderAlpha: 0.34,
            textColor: tc
        )
        badgeX += w + 12
    }

    // Bottom 4-zone micro legend bar
    let legendItems: [(String, NSColor)] = [
        ("Top 14% · 5 Quick Actions", Palette.orange),
        ("Left 7% · Brightness", Palette.yellow),
        ("Right 7% · Volume", Palette.cyan),
        ("Bottom 13% · Universal Media Bar", Palette.green)
    ]
    var lx = textX
    let ly: CGFloat = 324
    for (label, color) in legendItems {
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: lx, y: ly + 5, width: 9, height: 9))
        ctx.restoreGState()
        drawText(ctx, label, in: CGRect(x: lx + 15, y: ly, width: 220, height: 22), size: 13, weight: .medium, color: Palette.textMuted)
        let tw = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width
        lx += tw + 34
    }

    try savePNG(ctx, to: docsImagesDir.appendingPathComponent("padflow-banner.png"))
}

// MARK: - 5. docs/images/trackpad-zones.png (1600x1050) & .svg

do {
    let W = 1600, H = 1050
    let ctx = makeBitmapContext(width: W, height: H)
    let fullRect = CGRect(x: 0, y: 0, width: W, height: H)

    fillLinearGradient(
        ctx,
        path: CGPath(rect: fullRect, transform: nil),
        colors: [Palette.bgDeep, Palette.bgMid, Palette.bgDeep],
        locations: [0, 0.5, 1],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: CGFloat(W), y: CGFloat(H))
    )

    // Header
    drawText(ctx, "PadFlow Trackpad Zones & Default Thresholds", in: CGRect(x: 56, y: 38, width: 980, height: 46), size: 34, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Normalized [0, 1] × [0, 1] coordinate space · Top & Bottom edges own all four corners · Center stays 100% native macOS", in: CGRect(x: 56, y: 86, width: 1120, height: 26), size: 16, weight: .regular, color: Palette.textSecondary)
    _ = drawPillBadge(ctx, text: "PadZones Defaults", origin: CGPoint(x: 1368, y: 44), height: 34, horizontalPadding: 16, fontSize: 13.5, weight: .semibold, tint: Palette.cyan, fillAlpha: 0.14, borderAlpha: 0.36, textColor: Palette.cyanBright, mono: true)

    // Left panel: Realistic MacBook Trackpad Diagram
    let padCard = CGRect(x: 56, y: 138, width: 970, height: 856)
    drawGlassCard(ctx, rect: padCard, radius: 24)

    // Trackpad surface inside card (aspect ~ 1.45:1 like MacBook Force Touch pad)
    let pad = CGRect(x: 112, y: 214, width: 858, height: 590)
    let padPath = roundedRectPath(pad, radius: 34)
    fillLinearGradient(
        ctx,
        path: padPath,
        colors: [NSColor(srgbRed: 0.085, green: 0.10, blue: 0.155, alpha: 1.0), NSColor(srgbRed: 0.045, green: 0.055, blue: 0.092, alpha: 1.0)],
        locations: [0, 1],
        start: CGPoint(x: pad.minX, y: pad.minY),
        end: CGPoint(x: pad.maxX, y: pad.maxY)
    )

    let topH = pad.height * 0.14
    let botH = pad.height * 0.13
    let sideW = pad.width * 0.07

    ctx.saveGState()
    ctx.addPath(padPath)
    ctx.clip()

    // Top 14% — Orange (5 Buttons)
    let topRect = CGRect(x: pad.minX, y: pad.minY, width: pad.width, height: topH)
    ctx.setFillColor(Palette.orange.withAlphaComponent(0.22).cgColor)
    ctx.fill(topRect)

    let btnW = pad.width / 5.0
    let topButtonLabels = ["Notes", "Screenshot", "Mission Ctrl", "Play/Pause", "Mute"]
    let topButtonSubs = ["⇧⌘4", "Ctrl+↑", "⏯", "Audio"]
    for i in 0..<5 {
        let bx = pad.minX + CGFloat(i) * btnW
        let slotRect = CGRect(x: bx + 6, y: pad.minY + 6, width: btnW - 12, height: topH - 12)
        let sp = roundedRectPath(slotRect, radius: 12)
        ctx.saveGState()
        ctx.addPath(sp)
        ctx.setFillColor(Palette.orange.withAlphaComponent(0.20).cgColor)
        ctx.fillPath()
        ctx.addPath(sp)
        ctx.setLineWidth(1.2)
        ctx.setStrokeColor(Palette.orangeBright.withAlphaComponent(0.55).cgColor)
        ctx.strokePath()
        ctx.restoreGState()

        let title = "\(i + 1). \(topButtonLabels[i])"
        drawCenteredText(ctx, title, center: CGPoint(x: slotRect.midX, y: slotRect.midY - (i > 0 ? 8 : 0)), maxWidth: slotRect.width - 8, size: 13.5, weight: .bold, color: Palette.textPrimary)
        if i > 0 {
            drawCenteredText(ctx, topButtonSubs[i - 1], center: CGPoint(x: slotRect.midX, y: slotRect.midY + 11), maxWidth: slotRect.width - 8, size: 11.5, weight: .medium, color: Palette.orangeBright, mono: true)
        }
    }

    // Bottom 13% — Green (Universal Media Bar)
    let botRect = CGRect(x: pad.minX, y: pad.maxY - botH, width: pad.width, height: botH)
    ctx.setFillColor(Palette.green.withAlphaComponent(0.20).cgColor)
    ctx.fill(botRect)

    let halfW = pad.width * 0.5
    let leftHalf = CGRect(x: pad.minX + 6, y: botRect.minY + 6, width: halfW - 10, height: botH - 12)
    let rightHalf = CGRect(x: pad.minX + halfW + 4, y: botRect.minY + 6, width: halfW - 10, height: botH - 12)
    for (r, label, sub) in [
        (leftHalf, "◀  Left Half (x < 0.50)", "Tap: Rewind Seek (−5s…)  ·  Swipe ←: Previous Track"),
        (rightHalf, "Right Half (x ≥ 0.50)  ▶", "Tap: Forward Seek (+5s…)  ·  Swipe →: Next Track")
    ] {
        let rp = roundedRectPath(r, radius: 12)
        ctx.saveGState()
        ctx.addPath(rp)
        ctx.setFillColor(Palette.green.withAlphaComponent(0.18).cgColor)
        ctx.fillPath()
        ctx.addPath(rp)
        ctx.setLineWidth(1.2)
        ctx.setStrokeColor(Palette.greenBright.withAlphaComponent(0.55).cgColor)
        ctx.strokePath()
        ctx.restoreGState()
        drawCenteredText(ctx, label, center: CGPoint(x: r.midX, y: r.midY - 9), maxWidth: r.width - 16, size: 14, weight: .bold, color: Palette.textPrimary)
        drawCenteredText(ctx, sub, center: CGPoint(x: r.midX, y: r.midY + 11), maxWidth: r.width - 16, size: 11.5, weight: .medium, color: Palette.greenBright)
    }

    // Left 7% — Yellow (Brightness), clipped between Top and Bottom rows!
    let leftRect = CGRect(x: pad.minX, y: pad.minY + topH, width: sideW, height: pad.height - topH - botH)
    ctx.setFillColor(Palette.yellow.withAlphaComponent(0.24).cgColor)
    ctx.fill(leftRect)
    ctx.saveGState()
    ctx.setStrokeColor(Palette.yellowBright.withAlphaComponent(0.65).cgColor)
    ctx.setLineWidth(1.5)
    ctx.stroke(leftRect.insetBy(dx: 0.75, dy: 0.75))
    ctx.restoreGState()

    // Right 7% — Cyan (Volume), clipped between Top and Bottom rows!
    let rightRect = CGRect(x: pad.maxX - sideW, y: pad.minY + topH, width: sideW, height: pad.height - topH - botH)
    ctx.setFillColor(Palette.cyan.withAlphaComponent(0.24).cgColor)
    ctx.fill(rightRect)
    ctx.saveGState()
    ctx.setStrokeColor(Palette.cyanBright.withAlphaComponent(0.65).cgColor)
    ctx.setLineWidth(1.5)
    ctx.stroke(rightRect.insetBy(dx: 0.75, dy: 0.75))
    ctx.restoreGState()

    // Rotated vertical labels for Left & Right sliders
    ctx.saveGState()
    ctx.translateBy(x: leftRect.midX, y: leftRect.midY)
    ctx.rotate(by: -CGFloat.pi / 2)
    drawCenteredText(ctx, "BRIGHTNESS (7%) · Built-in + DDC/CI", center: .zero, maxWidth: 360, size: 13.5, weight: .bold, color: Palette.yellowBright)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.translateBy(x: rightRect.midX, y: rightRect.midY)
    ctx.rotate(by: CGFloat.pi / 2)
    drawCenteredText(ctx, "VOLUME (7%) · CoreAudio + Auto-Unmute", center: .zero, maxWidth: 360, size: 13.5, weight: .bold, color: Palette.cyanBright)
    ctx.restoreGState()

    // Center Native Zone
    let centerRect = CGRect(x: pad.minX + sideW, y: pad.minY + topH, width: pad.width - sideW * 2, height: pad.height - topH - botH)
    drawCenteredText(ctx, "100% Native macOS", center: CGPoint(x: centerRect.midX, y: centerRect.midY - 22), maxWidth: 500, size: 28, weight: .bold, color: Palette.textPrimary)
    drawCenteredText(ctx, "Cursor tracking · Clicks · Dragging · 2+ Finger Scroll, Pinch & Mission Control", center: CGPoint(x: centerRect.midX, y: centerRect.midY + 12), maxWidth: 540, size: 14.5, weight: .medium, color: Palette.textSecondary)
    drawCenteredText(ctx, "x ∈ (0.07, 0.93)  ·  y ∈ (0.13, 0.86)", center: CGPoint(x: centerRect.midX, y: centerRect.midY + 42), maxWidth: 420, size: 13, weight: .semibold, color: Palette.textMuted, mono: true)

    // Corner precedence markers on the 4 corners
    let corners = [
        CGPoint(x: pad.minX + 18, y: pad.minY + 18),
        CGPoint(x: pad.maxX - 18, y: pad.minY + 18),
        CGPoint(x: pad.minX + 18, y: pad.maxY - 18),
        CGPoint(x: pad.maxX - 18, y: pad.maxY - 18),
    ]
    for (idx, pt) in corners.enumerated() {
        let c = idx < 2 ? Palette.orangeBright : Palette.greenBright
        ctx.setFillColor(c.cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10))
    }

    ctx.restoreGState()

    // Outer trackpad frame border
    ctx.saveGState()
    ctx.addPath(padPath)
    ctx.setLineWidth(2.2)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // External coordinate & corner precedence callouts inside padCard
    drawCenteredText(ctx, "Top 14%  (y ≥ 0.86)  ·  5 Equal Buttons  ·  Owns Top Corners", center: CGPoint(x: pad.midX, y: 178), maxWidth: 720, size: 14.5, weight: .semibold, color: Palette.orangeBright)
    drawCenteredText(ctx, "Bottom 13%  (y ≤ 0.13)  ·  Universal Media Bar  ·  Owns Bottom Corners", center: CGPoint(x: pad.midX, y: 836), maxWidth: 740, size: 14.5, weight: .semibold, color: Palette.greenBright)

    // Corner Precedence & Coordinate Note Box at bottom of padCard
    let noteRect = CGRect(x: 96, y: 874, width: 890, height: 92)
    drawGlassCard(ctx, rect: noteRect, radius: 14, tint: Palette.indigo, fillAlpha: 0.55)
    drawText(ctx, "Corner Precedence Order:   top (y ≥ 1 − top)  →  bottom (y ≤ bottom)  →  left (x ≤ side)  →  right (x ≥ 1 − side)", in: CGRect(x: 118, y: 890, width: 846, height: 26), size: 14.5, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Top & Bottom rows own all four trackpad corners so corner taps never accidentally trigger Brightness or Volume sliders. Origin (0, 0) is bottom-left; (1, 1) is top-right.", in: CGRect(x: 118, y: 918, width: 846, height: 40), size: 13.5, weight: .regular, color: Palette.textSecondary)

    // Right panel: Two crisp spec cards
    // Card 1: Default Sensitivity Dimensions
    let dimCard = CGRect(x: 1054, y: 138, width: 490, height: 356)
    drawGlassCard(ctx, rect: dimCard, radius: 22)
    drawText(ctx, "Default Edge Sensitivity", in: CGRect(x: 1082, y: 162, width: 430, height: 30), size: 20, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Configurable per-edge in Menu Bar → Edge Sizes", in: CGRect(x: 1082, y: 192, width: 430, height: 22), size: 13, weight: .regular, color: Palette.textMuted)

    let edgeRows: [(String, String, String, NSColor)] = [
        ("Top Row (5 Buttons)", "14% (y ≥ 0.86)", "Range 8%–24%", Palette.orange),
        ("Bottom Bar (Media)", "13% (y ≤ 0.13)", "Range 8%–22%", Palette.green),
        ("Left Edge (Brightness)", "7% (x ≤ 0.07)", "Range 4%–16%", Palette.yellow),
        ("Right Edge (Volume)", "7% (x ≥ 0.93)", "Range 4%–16%", Palette.cyan),
        ("Slider Step Size", "0.06 / sens", "5% per step (⇧⌥ = 1.25%)", NSColor.white)
    ]
    var ry: CGFloat = 232
    for (name, val, sub, color) in edgeRows {
        let rowRect = CGRect(x: 1080, y: ry, width: 438, height: 44)
        ctx.saveGState()
        ctx.addPath(roundedRectPath(rowRect, radius: 10))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.045).cgColor)
        ctx.fillPath()
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: 1094, y: ry + 17, width: 10, height: 10))
        ctx.restoreGState()
        drawText(ctx, name, in: CGRect(x: 1114, y: ry + 7, width: 230, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
        drawText(ctx, sub, in: CGRect(x: 1114, y: ry + 25, width: 240, height: 16), size: 11.5, weight: .regular, color: Palette.textMuted)
        drawText(ctx, val, in: CGRect(x: 1356, y: ry + 13, width: 148, height: 20), size: 13, weight: .semibold, color: color, align: .right, mono: true)
        ry += 51
    }

    // Card 2: Exact Gesture & Guard Thresholds
    let threshCard = CGRect(x: 1054, y: 516, width: 490, height: 478)
    drawGlassCard(ctx, rect: threshCard, radius: 22)
    drawText(ctx, "Exact Gesture & Guard Thresholds", in: CGRect(x: 1082, y: 540, width: 430, height: 30), size: 20, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Deterministic rules enforced by PadFlowCore.Router", in: CGRect(x: 1082, y: 570, width: 430, height: 22), size: 13, weight: .regular, color: Palette.textMuted)

    let threshRows: [(String, String, NSColor)] = [
        ("Tap travel cap", "< 0.02 normalized", Palette.orangeBright),
        ("Tap duration cap", "< 250 ms (or physical click)", Palette.orangeBright),
        ("Directional claim", "≥ 0.03 & 1.5× axis ratio", Palette.cyanBright),
        ("Bottom swipe arm", "≥ 0.12 horizontal travel", Palette.greenBright),
        ("Upward veer cancel", "0.05 upward / 0.06 corridor", Palette.red),
        ("Post-arm reversal", "0.04 pullback cancels swipe", Palette.red),
        ("Seek chain window", "450 ms (±5s → ±10s → ±15s)", Palette.greenBright),
        ("Typing suppression", "300 ms after real keyDown", Palette.yellowBright),
        ("Palm rejection filter", "majorAxis ≥ 18.0 ignored", Palette.yellowBright)
    ]
    var ty: CGFloat = 608
    for (k, v, c) in threshRows {
        let r = CGRect(x: 1080, y: ty, width: 438, height: 36)
        ctx.saveGState()
        ctx.addPath(roundedRectPath(r, radius: 8))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.04).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        drawText(ctx, k, in: CGRect(x: 1094, y: ty + 9, width: 185, height: 20), size: 13, weight: .semibold, color: Palette.textPrimary)
        drawText(ctx, v, in: CGRect(x: 1278, y: ty + 9, width: 226, height: 20), size: 12.5, weight: .semibold, color: c, align: .right, mono: true)
        ty += 41
    }

    try savePNG(ctx, to: docsImagesDir.appendingPathComponent("trackpad-zones.png"))
}

let trackpadZonesSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 1050" width="1600" height="1050" font-family="-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'SF Pro Text', sans-serif">
  <defs>
    <linearGradient id="bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#090B12"/>
      <stop offset="50%" stop-color="#101420"/>
      <stop offset="100%" stop-color="#090B12"/>
    </linearGradient>
    <linearGradient id="card" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#1C2234" stop-opacity="0.72"/>
      <stop offset="100%" stop-color="#0E121E" stop-opacity="0.90"/>
    </linearGradient>
  </defs>
  <rect width="1600" height="1050" fill="url(#bg)"/>
  <text x="56" y="76" fill="#F5F7FC" font-size="34" font-weight="700">PadFlow Trackpad Zones &amp; Default Thresholds</text>
  <text x="56" y="108" fill="#AEB8D6" font-size="16">Normalized [0, 1] × [0, 1] coordinate space · Top &amp; Bottom edges own all four corners · Center stays 100% native macOS</text>
  <rect x="1364" y="44" width="180" height="34" rx="17" fill="#22D3EE" fill-opacity="0.14" stroke="#22D3EE" stroke-opacity="0.4"/>
  <text x="1454" y="66" text-anchor="middle" fill="#7AEFFF" font-size="13.5" font-weight="600" font-family="ui-monospace, SFMono-Regular, monospace">PadZones Defaults</text>

  <rect x="56" y="138" width="970" height="856" rx="24" fill="url(#card)" stroke="#FFFFFF" stroke-opacity="0.16" stroke-width="1.2"/>
  <text x="541" y="182" text-anchor="middle" fill="#FFB84D" font-size="15" font-weight="600">Top 14% (y ≥ 0.86) · 5 Equal Buttons · Owns Top Corners</text>

  <g>
    <clipPath id="padClip"><rect x="112" y="214" width="858" height="590" rx="34"/></clipPath>
    <rect x="112" y="214" width="858" height="590" rx="34" fill="#0F131F"/>
    <g clip-path="url(#padClip)">
      <rect x="112" y="214" width="858" height="82.6" fill="#FF8A2B" fill-opacity="0.22"/>
      <rect x="118" y="220" width="159.6" height="70.6" rx="12" fill="#FF8A2B" fill-opacity="0.20" stroke="#FFB84D" stroke-opacity="0.55"/>
      <rect x="289.6" y="220" width="159.6" height="70.6" rx="12" fill="#FF8A2B" fill-opacity="0.20" stroke="#FFB84D" stroke-opacity="0.55"/>
      <rect x="461.2" y="220" width="159.6" height="70.6" rx="12" fill="#FF8A2B" fill-opacity="0.20" stroke="#FFB84D" stroke-opacity="0.55"/>
      <rect x="632.8" y="220" width="159.6" height="70.6" rx="12" fill="#FF8A2B" fill-opacity="0.20" stroke="#FFB84D" stroke-opacity="0.55"/>
      <rect x="804.4" y="220" width="159.6" height="70.6" rx="12" fill="#FF8A2B" fill-opacity="0.20" stroke="#FFB84D" stroke-opacity="0.55"/>
      <text x="197.8" y="260" text-anchor="middle" fill="#F5F7FC" font-size="13.5" font-weight="700">1. Notes</text>
      <text x="369.4" y="252" text-anchor="middle" fill="#F5F7FC" font-size="13.5" font-weight="700">2. Screenshot</text>
      <text x="369.4" y="271" text-anchor="middle" fill="#FFB84D" font-size="11.5" font-family="ui-monospace, monospace">⇧⌘4</text>
      <text x="541" y="252" text-anchor="middle" fill="#F5F7FC" font-size="13.5" font-weight="700">3. Mission Ctrl</text>
      <text x="541" y="271" text-anchor="middle" fill="#FFB84D" font-size="11.5" font-family="ui-monospace, monospace">Ctrl+↑</text>
      <text x="712.6" y="252" text-anchor="middle" fill="#F5F7FC" font-size="13.5" font-weight="700">4. Play/Pause</text>
      <text x="712.6" y="271" text-anchor="middle" fill="#FFB84D" font-size="11.5">⏯</text>
      <text x="884.2" y="252" text-anchor="middle" fill="#F5F7FC" font-size="13.5" font-weight="700">5. Mute</text>
      <text x="884.2" y="271" text-anchor="middle" fill="#FFB84D" font-size="11.5">Audio</text>

      <rect x="112" y="727.3" width="858" height="76.7" fill="#28D170" fill-opacity="0.20"/>
      <rect x="118" y="733.3" width="419" height="64.7" rx="12" fill="#28D170" fill-opacity="0.18" stroke="#5CEB94" stroke-opacity="0.55"/>
      <rect x="545" y="733.3" width="419" height="64.7" rx="12" fill="#28D170" fill-opacity="0.18" stroke="#5CEB94" stroke-opacity="0.55"/>
      <text x="327.5" y="761" text-anchor="middle" fill="#F5F7FC" font-size="14" font-weight="700">◀ Left Half (x &lt; 0.50)</text>
      <text x="327.5" y="781" text-anchor="middle" fill="#5CEB94" font-size="11.5">Tap: Rewind Seek (−5s…) · Swipe ←: Previous</text>
      <text x="754.5" y="761" text-anchor="middle" fill="#F5F7FC" font-size="14" font-weight="700">Right Half (x ≥ 0.50) ▶</text>
      <text x="754.5" y="781" text-anchor="middle" fill="#5CEB94" font-size="11.5">Tap: Forward Seek (+5s…) · Swipe →: Next</text>

      <rect x="112" y="296.6" width="60.1" height="430.7" fill="#FCD138" fill-opacity="0.24" stroke="#FFE87A" stroke-opacity="0.65" stroke-width="1.5"/>
      <text x="142" y="512" text-anchor="middle" fill="#FFE87A" font-size="13.5" font-weight="700" transform="rotate(-90 142 512)">BRIGHTNESS (7%) · Built-in + DDC/CI</text>

      <rect x="909.9" y="296.6" width="60.1" height="430.7" fill="#22D3EE" fill-opacity="0.24" stroke="#7AEFFF" stroke-opacity="0.65" stroke-width="1.5"/>
      <text x="940" y="512" text-anchor="middle" fill="#7AEFFF" font-size="13.5" font-weight="700" transform="rotate(90 940 512)">VOLUME (7%) · CoreAudio + Auto-Unmute</text>

      <text x="541" y="498" text-anchor="middle" fill="#F5F7FC" font-size="28" font-weight="700">100% Native macOS</text>
      <text x="541" y="528" text-anchor="middle" fill="#AEB8D6" font-size="14.5" font-weight="500">Cursor tracking · Clicks · Dragging · 2+ Finger Scroll, Pinch &amp; Mission Control</text>
      <text x="541" y="556" text-anchor="middle" fill="#7A87A6" font-size="13" font-weight="600" font-family="ui-monospace, monospace">x ∈ (0.07, 0.93) · y ∈ (0.13, 0.86)</text>
    </g>
    <rect x="112" y="214" width="858" height="590" rx="34" fill="none" stroke="#FFFFFF" stroke-opacity="0.28" stroke-width="2.2"/>
  </g>

  <text x="541" y="840" text-anchor="middle" fill="#5CEB94" font-size="15" font-weight="600">Bottom 13% (y ≤ 0.13) · Universal Media Bar · Owns Bottom Corners</text>

  <rect x="96" y="874" width="890" height="92" rx="14" fill="#1C2234" fill-opacity="0.7" stroke="#6B78FA" stroke-opacity="0.4"/>
  <text x="118" y="908" fill="#F5F7FC" font-size="14.5" font-weight="700">Corner Precedence Order:  top (y ≥ 1 − top) → bottom (y ≤ bottom) → left (x ≤ side) → right (x ≥ 1 − side)</text>
  <text x="118" y="936" fill="#AEB8D6" font-size="13.5">Top &amp; Bottom rows own all four trackpad corners so corner taps never accidentally trigger Brightness or Volume sliders.</text>

  <rect x="1054" y="138" width="490" height="356" rx="22" fill="url(#card)" stroke="#FFFFFF" stroke-opacity="0.16" stroke-width="1.2"/>
  <text x="1082" y="182" fill="#F5F7FC" font-size="20" font-weight="700">Default Edge Sensitivity</text>
  <text x="1082" y="206" fill="#7A87A6" font-size="13">Configurable per-edge in Menu Bar → Edge Sizes</text>
  <g font-size="13.5">
    <rect x="1080" y="232" width="438" height="44" rx="10" fill="#FFFFFF" fill-opacity="0.045"/><circle cx="1099" cy="254" r="5" fill="#FF8A2B"/><text x="1114" y="253" fill="#F5F7FC" font-weight="600">Top Row (5 Buttons)</text><text x="1114" y="269" fill="#7A87A6" font-size="11.5">Range 8%–24%</text><text x="1504" y="259" text-anchor="end" fill="#FF8A2B" font-family="ui-monospace, monospace" font-weight="600">14% (y ≥ 0.86)</text>
    <rect x="1080" y="283" width="438" height="44" rx="10" fill="#FFFFFF" fill-opacity="0.045"/><circle cx="1099" cy="305" r="5" fill="#28D170"/><text x="1114" y="304" fill="#F5F7FC" font-weight="600">Bottom Bar (Media)</text><text x="1114" y="320" fill="#7A87A6" font-size="11.5">Range 8%–22%</text><text x="1504" y="310" text-anchor="end" fill="#28D170" font-family="ui-monospace, monospace" font-weight="600">13% (y ≤ 0.13)</text>
    <rect x="1080" y="334" width="438" height="44" rx="10" fill="#FFFFFF" fill-opacity="0.045"/><circle cx="1099" cy="356" r="5" fill="#FCD138"/><text x="1114" y="355" fill="#F5F7FC" font-weight="600">Left Edge (Brightness)</text><text x="1114" y="371" fill="#7A87A6" font-size="11.5">Range 4%–16%</text><text x="1504" y="361" text-anchor="end" fill="#FCD138" font-family="ui-monospace, monospace" font-weight="600">7% (x ≤ 0.07)</text>
    <rect x="1080" y="385" width="438" height="44" rx="10" fill="#FFFFFF" fill-opacity="0.045"/><circle cx="1099" cy="407" r="5" fill="#22D3EE"/><text x="1114" y="406" fill="#F5F7FC" font-weight="600">Right Edge (Volume)</text><text x="1114" y="422" fill="#7A87A6" font-size="11.5">Range 4%–16%</text><text x="1504" y="412" text-anchor="end" fill="#22D3EE" font-family="ui-monospace, monospace" font-weight="600">7% (x ≥ 0.93)</text>
    <rect x="1080" y="436" width="438" height="44" rx="10" fill="#FFFFFF" fill-opacity="0.045"/><circle cx="1099" cy="458" r="5" fill="#FFFFFF"/><text x="1114" y="457" fill="#F5F7FC" font-weight="600">Slider Step Size</text><text x="1114" y="473" fill="#7A87A6" font-size="11.5">5% per step (⇧⌥ = 1.25%)</text><text x="1504" y="463" text-anchor="end" fill="#F5F7FC" font-family="ui-monospace, monospace" font-weight="600">0.06 / sens</text>
  </g>

  <rect x="1054" y="516" width="490" height="478" rx="22" fill="url(#card)" stroke="#FFFFFF" stroke-opacity="0.16" stroke-width="1.2"/>
  <text x="1082" y="560" fill="#F5F7FC" font-size="20" font-weight="700">Exact Gesture &amp; Guard Thresholds</text>
  <text x="1082" y="584" fill="#7A87A6" font-size="13">Deterministic rules enforced by PadFlowCore.Router</text>
  <g font-size="13">
    <rect x="1080" y="608" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="630" fill="#F5F7FC" font-weight="600">Tap travel cap</text><text x="1504" y="630" text-anchor="end" fill="#FFB84D" font-family="ui-monospace, monospace" font-weight="600">&lt; 0.02 normalized</text>
    <rect x="1080" y="649" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="671" fill="#F5F7FC" font-weight="600">Tap duration cap</text><text x="1504" y="671" text-anchor="end" fill="#FFB84D" font-family="ui-monospace, monospace" font-weight="600">&lt; 250 ms (or physical click)</text>
    <rect x="1080" y="690" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="712" fill="#F5F7FC" font-weight="600">Directional claim</text><text x="1504" y="712" text-anchor="end" fill="#7AEFFF" font-family="ui-monospace, monospace" font-weight="600">≥ 0.03 &amp; 1.5× axis ratio</text>
    <rect x="1080" y="731" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="753" fill="#F5F7FC" font-weight="600">Bottom swipe arm</text><text x="1504" y="753" text-anchor="end" fill="#5CEB94" font-family="ui-monospace, monospace" font-weight="600">≥ 0.12 horizontal travel</text>
    <rect x="1080" y="772" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="794" fill="#F5F7FC" font-weight="600">Upward veer cancel</text><text x="1504" y="794" text-anchor="end" fill="#F5575C" font-family="ui-monospace, monospace" font-weight="600">0.05 upward / 0.06 corridor</text>
    <rect x="1080" y="813" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="835" fill="#F5F7FC" font-weight="600">Post-arm reversal</text><text x="1504" y="835" text-anchor="end" fill="#F5575C" font-family="ui-monospace, monospace" font-weight="600">0.04 pullback cancels swipe</text>
    <rect x="1080" y="854" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="876" fill="#F5F7FC" font-weight="600">Seek chain window</text><text x="1504" y="876" text-anchor="end" fill="#5CEB94" font-family="ui-monospace, monospace" font-weight="600">450 ms (±5s → ±10s → ±15s)</text>
    <rect x="1080" y="895" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="917" fill="#F5F7FC" font-weight="600">Typing suppression</text><text x="1504" y="917" text-anchor="end" fill="#FFE87A" font-family="ui-monospace, monospace" font-weight="600">300 ms after real keyDown</text>
    <rect x="1080" y="936" width="438" height="36" rx="8" fill="#FFFFFF" fill-opacity="0.04"/><text x="1094" y="958" fill="#F5F7FC" font-weight="600">Palm rejection filter</text><text x="1504" y="958" text-anchor="end" fill="#FFE87A" font-family="ui-monospace, monospace" font-weight="600">majorAxis ≥ 18.0 ignored</text>
  </g>
</svg>
"""
try trackpadZonesSVG.write(to: docsImagesDir.appendingPathComponent("trackpad-zones.svg"), atomically: true, encoding: .utf8)

// MARK: - 6. docs/images/gesture-rulebook.png (1600x1000) & .svg

func drawFlowArrow(_ ctx: CGContext, from: CGPoint, to: CGPoint, color: NSColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color.withAlphaComponent(0.75).cgColor)
    ctx.setLineWidth(2.2)
    ctx.move(to: from)
    ctx.addLine(to: CGPoint(x: to.x - 6, y: to.y))
    ctx.strokePath()

    let head = CGMutablePath()
    head.move(to: to)
    head.addLine(to: CGPoint(x: to.x - 10, y: to.y - 5.5))
    head.addLine(to: CGPoint(x: to.x - 10, y: to.y + 5.5))
    head.closeSubpath()
    ctx.addPath(head)
    ctx.setFillColor(color.withAlphaComponent(0.85).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
}

func drawFlowStep(_ ctx: CGContext, rect: CGRect, title: String, detail: String, tint: NSColor, badge: String? = nil) {
    drawGlassCard(ctx, rect: rect, radius: 14, tint: tint, fillAlpha: 0.65)
    if let badge = badge {
        _ = drawPillBadge(ctx, text: badge, origin: CGPoint(x: rect.minX + 14, y: rect.minY + 12), height: 22, horizontalPadding: 9, fontSize: 11, weight: .bold, tint: tint, fillAlpha: 0.18, borderAlpha: 0.42, textColor: tint, mono: true)
        drawText(ctx, title, in: CGRect(x: rect.minX + 14, y: rect.minY + 40, width: rect.width - 28, height: 22), size: 14.5, weight: .bold, color: Palette.textPrimary)
        drawText(ctx, detail, in: CGRect(x: rect.minX + 14, y: rect.minY + 64, width: rect.width - 28, height: rect.height - 74), size: 12.5, weight: .regular, color: Palette.textSecondary)
    } else {
        drawText(ctx, title, in: CGRect(x: rect.minX + 14, y: rect.minY + 14, width: rect.width - 28, height: 22), size: 14.5, weight: .bold, color: Palette.textPrimary)
        drawText(ctx, detail, in: CGRect(x: rect.minX + 14, y: rect.minY + 40, width: rect.width - 28, height: rect.height - 50), size: 12.5, weight: .regular, color: Palette.textSecondary)
    }
}

do {
    let W = 1600, H = 1000
    let ctx = makeBitmapContext(width: W, height: H)
    let fullRect = CGRect(x: 0, y: 0, width: W, height: H)

    fillLinearGradient(
        ctx,
        path: CGPath(rect: fullRect, transform: nil),
        colors: [Palette.bgDeep, Palette.bgMid, Palette.bgDeep],
        locations: [0, 0.5, 1],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: CGFloat(W), y: CGFloat(H))
    )

    drawText(ctx, "PadFlow Gesture Rulebook", in: CGRect(x: 56, y: 34, width: 760, height: 46), size: 34, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Four deterministic state machines separating live sliders, veer-safe actions, double-tap seek chains, and native macOS gestures", in: CGRect(x: 56, y: 80, width: 1220, height: 26), size: 16, weight: .regular, color: Palette.textSecondary)

    let laneX: CGFloat = 56
    let laneW: CGFloat = 1488
    let laneH: CGFloat = 192
    let gap: CGFloat = 22

    // Lane 1: Live Sliders
    let y1: CGFloat = 128
    drawGlassCard(ctx, rect: CGRect(x: laneX, y: y1, width: laneW, height: laneH), radius: 20, tint: Palette.cyan, fillAlpha: 0.45)
    _ = drawPillBadge(ctx, text: "LANE 1 · LIVE SLIDERS", origin: CGPoint(x: laneX + 22, y: y1 + 16), height: 26, horizontalPadding: 12, fontSize: 11.5, weight: .bold, tint: Palette.cyan, fillAlpha: 0.16, borderAlpha: 0.42, textColor: Palette.cyanBright, mono: true)
    drawText(ctx, "Left Edge (Brightness) & Right Edge (Volume) — Exempt from Lift-Commit & Veer-Cancel", in: CGRect(x: laneX + 216, y: y1 + 19, width: 920, height: 24), size: 16, weight: .bold, color: Palette.textPrimary)

    let l1Steps: [(String, String, NSColor, String)] = [
        ("1. Touch in 7% Side Edge", "x ≤ 0.07 (Brightness) or x ≥ 0.93 (Volume), between Top & Bottom rows.", Palette.yellow, "ZONE"),
        ("2. Vertical Claim", "|dy| ≥ 0.03 and |dy| > 1.5× |dx|. Cross-axis |dx| ≥ 0.03 yields to native.", Palette.cyan, "≥ 0.03 · 1.5×"),
        ("3. Live Continuous Steps", "Each 0.06 / sens step applies 5% (0.050). Hold ⇧⌥ for ×0.25 fine (1.25%).", Palette.cyanBright, "LIVE"),
        ("4. Lift Ends Cleanly", "Changes apply live during drag. Built-in DisplayServices + DDC/CI / CoreAudio.", Palette.green, "EXEMPT")
    ]
    for (i, st) in l1Steps.enumerated() {
        let sx = laneX + 22 + CGFloat(i) * 366
        let r = CGRect(x: sx, y: y1 + 54, width: 334, height: 120)
        drawFlowStep(ctx, rect: r, title: st.0, detail: st.1, tint: st.2, badge: st.3)
        if i < 3 {
            drawFlowArrow(ctx, from: CGPoint(x: r.maxX + 4, y: r.midY), to: CGPoint(x: r.maxX + 28, y: r.midY), color: Palette.cyanBright)
        }
    }

    // Lane 2: Commit-on-Lift + Veer-to-Cancel
    let y2 = y1 + laneH + gap
    drawGlassCard(ctx, rect: CGRect(x: laneX, y: y2, width: laneW, height: laneH), radius: 20, tint: Palette.orange, fillAlpha: 0.45)
    _ = drawPillBadge(ctx, text: "LANE 2 · COMMIT-ON-LIFT", origin: CGPoint(x: laneX + 22, y: y2 + 16), height: 26, horizontalPadding: 12, fontSize: 11.5, weight: .bold, tint: Palette.orange, fillAlpha: 0.16, borderAlpha: 0.42, textColor: Palette.orangeBright, mono: true)
    drawText(ctx, "Top 5 Buttons & Bottom Track Swipe — Preview Before Commit, Veer or Pull Back to Cancel", in: CGRect(x: laneX + 228, y: y2 + 19, width: 920, height: 24), size: 16, weight: .bold, color: Palette.textPrimary)

    let l2Steps: [(String, String, NSColor, String)] = [
        ("Top Button Touch (y ≥ 0.86)", "Highlights slot 0..4 on HUD. Travel < 0.02 & < 250 ms (or click) fires on lift.", Palette.orange, "TOP 14%"),
        ("Top Veer / Drift Cancel", "Travel ≥ 0.02 or crossing into a neighboring button slot cancels immediately.", Palette.red, "CANCEL"),
        ("Bottom Swipe Arm (y ≤ 0.13)", "|dx| ≥ 0.03 (1.5×) claims; |dx| ≥ 0.12 arms Prev/Next ('Release for Next ⏭').", Palette.green, "ARM ≥ 0.12"),
        ("Veer or Pullback Cancels", "0.05 upward veer, leaving y > bottom + 0.06, or 0.04 reversal cancels swipe.", Palette.red, "VEER SAFE")
    ]
    for (i, st) in l2Steps.enumerated() {
        let sx = laneX + 22 + CGFloat(i) * 366
        let r = CGRect(x: sx, y: y2 + 54, width: 334, height: 120)
        drawFlowStep(ctx, rect: r, title: st.0, detail: st.1, tint: st.2, badge: st.3)
        if i == 0 || i == 2 {
            drawFlowArrow(ctx, from: CGPoint(x: r.maxX + 4, y: r.midY), to: CGPoint(x: r.maxX + 28, y: r.midY), color: Palette.red)
        }
    }

    // Lane 3: Double-Tap Seek Chain
    let y3 = y2 + laneH + gap
    drawGlassCard(ctx, rect: CGRect(x: laneX, y: y3, width: laneW, height: laneH), radius: 20, tint: Palette.green, fillAlpha: 0.45)
    _ = drawPillBadge(ctx, text: "LANE 3 · SEEK CHAIN", origin: CGPoint(x: laneX + 22, y: y3 + 16), height: 26, horizontalPadding: 12, fontSize: 11.5, weight: .bold, tint: Palette.green, fillAlpha: 0.16, borderAlpha: 0.42, textColor: Palette.greenBright, mono: true)
    drawText(ctx, "Bottom Media Bar Double-Tap Seek — 450 ms Same-Side Window (Left = −Seconds, Right = +Seconds)", in: CGRect(x: laneX + 214, y: y3 + 19, width: 1020, height: 24), size: 16, weight: .bold, color: Palette.textPrimary)

    let l3Steps: [(String, String, NSColor, String)] = [
        ("Tap 1 → Silent Arm", "Arms 450 ms same-side window (0s, zero subprocess spawn). Prevents accidental taps.", Palette.green, "1 TAP = ARM"),
        ("Tap 2 (≤ 450 ms) → ±5s", "Commits −5s (left half) or +5s (right half) via MediaRemoteAdapter.", Palette.greenBright, "2 = ±5s"),
        ("Tap 3 (≤ 450 ms) → ±10s", "Steps chain to ±10s in the same direction and resets the 450 ms timer.", Palette.greenBright, "3 = ±10s"),
        ("Tap 4+ → ±15s, ±20s…", "Each extra tap adds ±5s. Switching sides or > 450 ms gap resets chain cleanly.", Palette.cyanBright, "4 = ±15s")
    ]
    for (i, st) in l3Steps.enumerated() {
        let sx = laneX + 22 + CGFloat(i) * 366
        let r = CGRect(x: sx, y: y3 + 54, width: 334, height: 120)
        drawFlowStep(ctx, rect: r, title: st.0, detail: st.1, tint: st.2, badge: st.3)
        if i < 3 {
            drawFlowArrow(ctx, from: CGPoint(x: r.maxX + 4, y: r.midY), to: CGPoint(x: r.maxX + 28, y: r.midY), color: Palette.greenBright)
        }
    }

    // Lane 4: Instant 2-Finger Passthrough & Safety Guards
    let y4 = y3 + laneH + gap
    drawGlassCard(ctx, rect: CGRect(x: laneX, y: y4, width: laneW, height: laneH), radius: 20, tint: Palette.indigo, fillAlpha: 0.45)
    _ = drawPillBadge(ctx, text: "LANE 4 · PASSTHROUGH & GUARDS", origin: CGPoint(x: laneX + 22, y: y4 + 16), height: 26, horizontalPadding: 12, fontSize: 11.5, weight: .bold, tint: Palette.indigo, fillAlpha: 0.22, borderAlpha: 0.50, textColor: NSColor(srgbRed: 0.75, green: 0.80, blue: 1.0, alpha: 1.0), mono: true)
    drawText(ctx, "Instant 2-Finger Native Passthrough, Palm Rejection, and Typing Suppression", in: CGRect(x: laneX + 288, y: y4 + 19, width: 920, height: 24), size: 16, weight: .bold, color: Palette.textPrimary)

    let l4Steps: [(String, String, NSColor, String)] = [
        ("2+ Fingers Detected", "Immediately enters .passthrough and emits .cancel for any active edge gesture.", Palette.indigo, "≥ 2 FINGERS"),
        ("100% Native macOS", "Two-finger scroll, pinch-to-zoom, desktop swipe, and Force Touch stay untouched.", Palette.cyanBright, "NATIVE"),
        ("Palm Rejection Filter", "Contacts with majorAxis ≥ 18.0 are filtered before entering PadFlowCore.Router.", Palette.yellow, "AXIS ≥ 18.0"),
        ("Typing Suppression", "Real keyboard keyDown suppresses edge triggers for 300 ms (excludes own shortcuts).", Palette.yellowBright, "300 ms")
    ]
    for (i, st) in l4Steps.enumerated() {
        let sx = laneX + 22 + CGFloat(i) * 366
        let r = CGRect(x: sx, y: y4 + 54, width: 334, height: 120)
        drawFlowStep(ctx, rect: r, title: st.0, detail: st.1, tint: st.2, badge: st.3)
        if i == 0 {
            drawFlowArrow(ctx, from: CGPoint(x: r.maxX + 4, y: r.midY), to: CGPoint(x: r.maxX + 28, y: r.midY), color: Palette.cyanBright)
        }
    }

    try savePNG(ctx, to: docsImagesDir.appendingPathComponent("gesture-rulebook.png"))
}

let gestureRulebookSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 1000" width="1600" height="1000" font-family="-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'SF Pro Text', sans-serif">
  <defs>
    <linearGradient id="bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#090B12"/>
      <stop offset="50%" stop-color="#101420"/>
      <stop offset="100%" stop-color="#090B12"/>
    </linearGradient>
    <linearGradient id="laneBg" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#181F31" stop-opacity="0.72"/>
      <stop offset="100%" stop-color="#0D111D" stop-opacity="0.90"/>
    </linearGradient>
  </defs>
  <rect width="1600" height="1000" fill="url(#bg)"/>
  <text x="56" y="72" fill="#F5F7FC" font-size="34" font-weight="700">PadFlow Gesture Rulebook</text>
  <text x="56" y="100" fill="#AEB8D6" font-size="16">Four deterministic state machines separating live sliders, veer-safe actions, double-tap seek chains, and native macOS gestures</text>

  <!-- Lane 1 -->
  <rect x="56" y="128" width="1488" height="192" rx="20" fill="url(#laneBg)" stroke="#22D3EE" stroke-opacity="0.35"/>
  <rect x="78" y="144" width="176" height="26" rx="13" fill="#22D3EE" fill-opacity="0.16" stroke="#22D3EE" stroke-opacity="0.45"/>
  <text x="166" y="161" text-anchor="middle" fill="#7AEFFF" font-size="11.5" font-weight="700" font-family="ui-monospace, monospace">LANE 1 · LIVE SLIDERS</text>
  <text x="272" y="162" fill="#F5F7FC" font-size="16" font-weight="700">Left Edge (Brightness) &amp; Right Edge (Volume) — Exempt from Lift-Commit &amp; Veer-Cancel</text>
  <g>
    <rect x="78" y="182" width="334" height="120" rx="14" fill="#121826" stroke="#FCD138" stroke-opacity="0.45"/><text x="92" y="206" fill="#FCD138" font-size="11" font-weight="700" font-family="ui-monospace, monospace">ZONE</text><text x="92" y="232" fill="#F5F7FC" font-size="14.5" font-weight="700">1. Touch in 7% Side Edge</text><text x="92" y="256" fill="#AEB8D6" font-size="12.5">x ≤ 0.07 (Brightness) or x ≥ 0.93 (Volume),</text><text x="92" y="274" fill="#AEB8D6" font-size="12.5">between Top &amp; Bottom rows.</text>
    <path d="M416 242 L438 242" stroke="#7AEFFF" stroke-width="2.2"/><polygon points="444,242 434,236.5 434,247.5" fill="#7AEFFF"/>
    <rect x="444" y="182" width="334" height="120" rx="14" fill="#121826" stroke="#22D3EE" stroke-opacity="0.45"/><text x="458" y="206" fill="#7AEFFF" font-size="11" font-weight="700" font-family="ui-monospace, monospace">≥ 0.03 · 1.5×</text><text x="458" y="232" fill="#F5F7FC" font-size="14.5" font-weight="700">2. Vertical Claim</text><text x="458" y="256" fill="#AEB8D6" font-size="12.5">|dy| ≥ 0.03 and |dy| &gt; 1.5× |dx|.</text><text x="458" y="274" fill="#AEB8D6" font-size="12.5">Cross-axis |dx| ≥ 0.03 yields to native.</text>
    <path d="M782 242 L804 242" stroke="#7AEFFF" stroke-width="2.2"/><polygon points="810,242 800,236.5 800,247.5" fill="#7AEFFF"/>
    <rect x="810" y="182" width="334" height="120" rx="14" fill="#121826" stroke="#7AEFFF" stroke-opacity="0.45"/><text x="824" y="206" fill="#7AEFFF" font-size="11" font-weight="700" font-family="ui-monospace, monospace">LIVE</text><text x="824" y="232" fill="#F5F7FC" font-size="14.5" font-weight="700">3. Live Continuous Steps</text><text x="824" y="256" fill="#AEB8D6" font-size="12.5">Each 0.06 / sens step applies 5% (0.050).</text><text x="824" y="274" fill="#AEB8D6" font-size="12.5">Hold ⇧⌥ for ×0.25 fine control (1.25%).</text>
    <path d="M1148 242 L1170 242" stroke="#7AEFFF" stroke-width="2.2"/><polygon points="1176,242 1166,236.5 1166,247.5" fill="#7AEFFF"/>
    <rect x="1176" y="182" width="334" height="120" rx="14" fill="#121826" stroke="#28D170" stroke-opacity="0.45"/><text x="1190" y="206" fill="#5CEB94" font-size="11" font-weight="700" font-family="ui-monospace, monospace">EXEMPT</text><text x="1190" y="232" fill="#F5F7FC" font-size="14.5" font-weight="700">4. Lift Ends Cleanly</text><text x="1190" y="256" fill="#AEB8D6" font-size="12.5">Changes apply live during drag via</text><text x="1190" y="274" fill="#AEB8D6" font-size="12.5">DisplayServices + DDC/CI / CoreAudio.</text>
  </g>

  <!-- Lane 2 -->
  <rect x="56" y="342" width="1488" height="192" rx="20" fill="url(#laneBg)" stroke="#FF8A2B" stroke-opacity="0.35"/>
  <rect x="78" y="358" width="190" height="26" rx="13" fill="#FF8A2B" fill-opacity="0.16" stroke="#FF8A2B" stroke-opacity="0.45"/>
  <text x="173" y="375" text-anchor="middle" fill="#FFB84D" font-size="11.5" font-weight="700" font-family="ui-monospace, monospace">LANE 2 · COMMIT-ON-LIFT</text>
  <text x="284" y="376" fill="#F5F7FC" font-size="16" font-weight="700">Top 5 Buttons &amp; Bottom Track Swipe — Preview Before Commit, Veer or Pull Back to Cancel</text>
  <g>
    <rect x="78" y="396" width="334" height="120" rx="14" fill="#121826" stroke="#FF8A2B" stroke-opacity="0.45"/><text x="92" y="420" fill="#FFB84D" font-size="11" font-weight="700" font-family="ui-monospace, monospace">TOP 14%</text><text x="92" y="446" fill="#F5F7FC" font-size="14.5" font-weight="700">Top Button Touch (y ≥ 0.86)</text><text x="92" y="470" fill="#AEB8D6" font-size="12.5">Highlights slot 0..4 on HUD. Travel &lt; 0.02</text><text x="92" y="488" fill="#AEB8D6" font-size="12.5">&amp; &lt; 250 ms (or physical click) fires on lift.</text>
    <path d="M416 456 L438 456" stroke="#F5575C" stroke-width="2.2"/><polygon points="444,456 434,450.5 434,461.5" fill="#F5575C"/>
    <rect x="444" y="396" width="334" height="120" rx="14" fill="#121826" stroke="#F5575C" stroke-opacity="0.45"/><text x="458" y="420" fill="#F5575C" font-size="11" font-weight="700" font-family="ui-monospace, monospace">CANCEL</text><text x="458" y="446" fill="#F5F7FC" font-size="14.5" font-weight="700">Top Veer / Drift Cancel</text><text x="458" y="470" fill="#AEB8D6" font-size="12.5">Travel ≥ 0.02 or crossing into another</text><text x="458" y="488" fill="#AEB8D6" font-size="12.5">button slot cancels immediately.</text>
    <rect x="810" y="396" width="334" height="120" rx="14" fill="#121826" stroke="#28D170" stroke-opacity="0.45"/><text x="824" y="420" fill="#5CEB94" font-size="11" font-weight="700" font-family="ui-monospace, monospace">ARM ≥ 0.12</text><text x="824" y="446" fill="#F5F7FC" font-size="14.5" font-weight="700">Bottom Swipe Arm (y ≤ 0.13)</text><text x="824" y="470" fill="#AEB8D6" font-size="12.5">|dx| ≥ 0.03 (1.5×) claims; |dx| ≥ 0.12 arms</text><text x="824" y="488" fill="#AEB8D6" font-size="12.5">Prev/Next ('Release for Next ⏭').</text>
    <path d="M1148 456 L1170 456" stroke="#F5575C" stroke-width="2.2"/><polygon points="1176,456 1166,450.5 1166,461.5" fill="#F5575C"/>
    <rect x="1176" y="396" width="334" height="120" rx="14" fill="#121826" stroke="#F5575C" stroke-opacity="0.45"/><text x="1190" y="420" fill="#F5575C" font-size="11" font-weight="700" font-family="ui-monospace, monospace">VEER SAFE</text><text x="1190" y="446" fill="#F5F7FC" font-size="14.5" font-weight="700">Veer or Pullback Cancels</text><text x="1190" y="470" fill="#AEB8D6" font-size="12.5">0.05 upward veer, y &gt; bottom + 0.06, or</text><text x="1190" y="488" fill="#AEB8D6" font-size="12.5">0.04 reversal pullback cancels swipe.</text>
  </g>

  <!-- Lane 3 -->
  <rect x="56" y="556" width="1488" height="192" rx="20" fill="url(#laneBg)" stroke="#28D170" stroke-opacity="0.35"/>
  <rect x="78" y="572" width="174" height="26" rx="13" fill="#28D170" fill-opacity="0.16" stroke="#28D170" stroke-opacity="0.45"/>
  <text x="165" y="589" text-anchor="middle" fill="#5CEB94" font-size="11.5" font-weight="700" font-family="ui-monospace, monospace">LANE 3 · SEEK CHAIN</text>
  <text x="270" y="590" fill="#F5F7FC" font-size="16" font-weight="700">Bottom Media Bar Double-Tap Seek — 450 ms Same-Side Window (Left = −Seconds, Right = +Seconds)</text>
  <g>
    <rect x="78" y="610" width="334" height="120" rx="14" fill="#121826" stroke="#28D170" stroke-opacity="0.45"/><text x="92" y="634" fill="#5CEB94" font-size="11" font-weight="700" font-family="ui-monospace, monospace">1 TAP = ARM</text><text x="92" y="660" fill="#F5F7FC" font-size="14.5" font-weight="700">Tap 1 → Silent Arm</text><text x="92" y="684" fill="#AEB8D6" font-size="12.5">Arms 450 ms same-side window (0s, zero</text><text x="92" y="702" fill="#AEB8D6" font-size="12.5">subprocess spawn). Guards stray taps.</text>
    <path d="M416 670 L438 670" stroke="#5CEB94" stroke-width="2.2"/><polygon points="444,670 434,664.5 434,675.5" fill="#5CEB94"/>
    <rect x="444" y="610" width="334" height="120" rx="14" fill="#121826" stroke="#5CEB94" stroke-opacity="0.45"/><text x="458" y="634" fill="#5CEB94" font-size="11" font-weight="700" font-family="ui-monospace, monospace">2 = ±5s</text><text x="458" y="660" fill="#F5F7FC" font-size="14.5" font-weight="700">Tap 2 (≤ 450 ms) → ±5s</text><text x="458" y="684" fill="#AEB8D6" font-size="12.5">Commits −5s (left half) or +5s (right half)</text><text x="458" y="702" fill="#AEB8D6" font-size="12.5">via MediaRemoteAdapter.</text>
    <path d="M782 670 L804 670" stroke="#5CEB94" stroke-width="2.2"/><polygon points="810,670 800,664.5 800,675.5" fill="#5CEB94"/>
    <rect x="810" y="610" width="334" height="120" rx="14" fill="#121826" stroke="#5CEB94" stroke-opacity="0.45"/><text x="824" y="634" fill="#5CEB94" font-size="11" font-weight="700" font-family="ui-monospace, monospace">3 = ±10s</text><text x="824" y="660" fill="#F5F7FC" font-size="14.5" font-weight="700">Tap 3 (≤ 450 ms) → ±10s</text><text x="824" y="684" fill="#AEB8D6" font-size="12.5">Steps chain to ±10s in same direction</text><text x="824" y="702" fill="#AEB8D6" font-size="12.5">and resets the 450 ms timer.</text>
    <path d="M1148 670 L1170 670" stroke="#5CEB94" stroke-width="2.2"/><polygon points="1176,670 1166,664.5 1166,675.5" fill="#5CEB94"/>
    <rect x="1176" y="610" width="334" height="120" rx="14" fill="#121826" stroke="#22D3EE" stroke-opacity="0.45"/><text x="1190" y="634" fill="#7AEFFF" font-size="11" font-weight="700" font-family="ui-monospace, monospace">4 = ±15s</text><text x="1190" y="660" fill="#F5F7FC" font-size="14.5" font-weight="700">Tap 4+ → ±15s, ±20s…</text><text x="1190" y="684" fill="#AEB8D6" font-size="12.5">Each tap adds ±5s. Side flip or &gt; 450 ms</text><text x="1190" y="702" fill="#AEB8D6" font-size="12.5">gap resets chain cleanly.</text>
  </g>

  <!-- Lane 4 -->
  <rect x="56" y="770" width="1488" height="192" rx="20" fill="url(#laneBg)" stroke="#6B78FA" stroke-opacity="0.35"/>
  <rect x="78" y="786" width="248" height="26" rx="13" fill="#6B78FA" fill-opacity="0.20" stroke="#6B78FA" stroke-opacity="0.50"/>
  <text x="202" y="803" text-anchor="middle" fill="#BFC7FF" font-size="11.5" font-weight="700" font-family="ui-monospace, monospace">LANE 4 · PASSTHROUGH &amp; GUARDS</text>
  <text x="344" y="804" fill="#F5F7FC" font-size="16" font-weight="700">Instant 2-Finger Native Passthrough, Palm Rejection, and Typing Suppression</text>
  <g>
    <rect x="78" y="824" width="334" height="120" rx="14" fill="#121826" stroke="#6B78FA" stroke-opacity="0.45"/><text x="92" y="848" fill="#BFC7FF" font-size="11" font-weight="700" font-family="ui-monospace, monospace">≥ 2 FINGERS</text><text x="92" y="874" fill="#F5F7FC" font-size="14.5" font-weight="700">2+ Fingers Detected</text><text x="92" y="898" fill="#AEB8D6" font-size="12.5">Immediately enters .passthrough and emits</text><text x="92" y="916" fill="#AEB8D6" font-size="12.5">.cancel for any active edge gesture.</text>
    <path d="M416 884 L438 884" stroke="#7AEFFF" stroke-width="2.2"/><polygon points="444,884 434,878.5 434,889.5" fill="#7AEFFF"/>
    <rect x="444" y="824" width="334" height="120" rx="14" fill="#121826" stroke="#22D3EE" stroke-opacity="0.45"/><text x="458" y="848" fill="#7AEFFF" font-size="11" font-weight="700" font-family="ui-monospace, monospace">NATIVE</text><text x="458" y="874" fill="#F5F7FC" font-size="14.5" font-weight="700">100% Native macOS</text><text x="458" y="898" fill="#AEB8D6" font-size="12.5">Two-finger scroll, pinch-to-zoom, desktop</text><text x="458" y="916" fill="#AEB8D6" font-size="12.5">swipe, and Force Touch stay untouched.</text>
    <rect x="810" y="824" width="334" height="120" rx="14" fill="#121826" stroke="#FCD138" stroke-opacity="0.45"/><text x="824" y="848" fill="#FCD138" font-size="11" font-weight="700" font-family="ui-monospace, monospace">AXIS ≥ 18.0</text><text x="824" y="874" fill="#F5F7FC" font-size="14.5" font-weight="700">Palm Rejection Filter</text><text x="824" y="898" fill="#AEB8D6" font-size="12.5">Contacts with majorAxis ≥ 18.0 are filtered</text><text x="824" y="916" fill="#AEB8D6" font-size="12.5">before entering PadFlowCore.Router.</text>
    <rect x="1176" y="824" width="334" height="120" rx="14" fill="#121826" stroke="#FFE87A" stroke-opacity="0.45"/><text x="1190" y="848" fill="#FFE87A" font-size="11" font-weight="700" font-family="ui-monospace, monospace">300 ms</text><text x="1190" y="874" fill="#F5F7FC" font-size="14.5" font-weight="700">Typing Suppression</text><text x="1190" y="898" fill="#AEB8D6" font-size="12.5">Real keyboard keyDown suppresses edge</text><text x="1190" y="916" fill="#AEB8D6" font-size="12.5">triggers for 300 ms (excludes own shortcuts).</text>
  </g>
</svg>
"""
try gestureRulebookSVG.write(to: docsImagesDir.appendingPathComponent("gesture-rulebook.svg"), atomically: true, encoding: .utf8)

// MARK: - 7. docs/images/hud-and-popover-preview.png (1600x1000)

do {
    let W = 1600, H = 1000
    let ctx = makeBitmapContext(width: W, height: H)
    let fullRect = CGRect(x: 0, y: 0, width: W, height: H)

    // macOS dark aurora wallpaper backdrop so Liquid Glass refraction looks authentic
    fillLinearGradient(
        ctx,
        path: CGPath(rect: fullRect, transform: nil),
        colors: [
            NSColor(srgbRed: 0.045, green: 0.055, blue: 0.11, alpha: 1.0),
            NSColor(srgbRed: 0.085, green: 0.075, blue: 0.16, alpha: 1.0),
            NSColor(srgbRed: 0.040, green: 0.065, blue: 0.12, alpha: 1.0)
        ],
        locations: [0, 0.5, 1],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: CGFloat(W), y: CGFloat(H))
    )
    drawRadialGlow(ctx, center: CGPoint(x: 340, y: 380), radius: 420, color: Palette.indigo, alpha: 0.28)
    drawRadialGlow(ctx, center: CGPoint(x: 1180, y: 310), radius: 380, color: Palette.cyan, alpha: 0.20)
    drawRadialGlow(ctx, center: CGPoint(x: 1140, y: 760), radius: 380, color: Palette.orange, alpha: 0.16)

    // Section title
    drawText(ctx, "Liquid Glass Popover & Per-Side Contextual HUD", in: CGRect(x: 56, y: 34, width: 1000, height: 42), size: 32, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "macOS 26+ native Liquid Glass with macOS 14–25 frosted specular fallback · ~0.0% idle CPU", in: CGRect(x: 56, y: 76, width: 1000, height: 24), size: 15, weight: .medium, color: Palette.textSecondary)

    // ---------------------------------------------------------
    // LEFT COLUMN: Liquid Glass Menu Bar Popover Mockup
    // ---------------------------------------------------------
    drawText(ctx, "MENU BAR POPOVER", in: CGRect(x: 72, y: 122, width: 420, height: 20), size: 12, weight: .bold, color: Palette.cyanBright, mono: true)

    let pop = CGRect(x: 72, y: 148, width: 432, height: 794)
    drawGlassCard(ctx, rect: pop, radius: 24, tint: nil, fillAlpha: 0.70)

    // 1. Header Card
    let hdr = CGRect(x: pop.minX + 18, y: pop.minY + 18, width: pop.width - 36, height: 70)
    drawGlassCard(ctx, rect: hdr, radius: 16, fillAlpha: 0.72)
    ctx.saveGState()
    ctx.translateBy(x: hdr.minX + 14, y: hdr.minY + 16)
    drawPadFlowIcon(ctx, canvasSize: 38, includeShadow: false, iconGridPadding: false)
    ctx.restoreGState()
    drawText(ctx, "PadFlow", in: CGRect(x: hdr.minX + 62, y: hdr.minY + 14, width: 120, height: 22), size: 17, weight: .bold, color: Palette.textPrimary)
    ctx.setFillColor(Palette.greenBright.cgColor)
    ctx.fillEllipse(in: CGRect(x: hdr.minX + 62, y: hdr.minY + 42, width: 8, height: 8))
    drawText(ctx, "Active · 1 Trackpad", in: CGRect(x: hdr.minX + 75, y: hdr.minY + 38, width: 150, height: 18), size: 12, weight: .medium, color: Palette.textSecondary)

    // Toggle Pill ON
    let togRect = CGRect(x: hdr.maxX - 58, y: hdr.midY - 13, width: 44, height: 26)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(togRect, radius: 13))
    ctx.setFillColor(Palette.green.cgColor)
    ctx.fillPath()
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: togRect.maxX - 23, y: togRect.minY + 3, width: 20, height: 20))
    ctx.restoreGState()

    // 2. Live Control Card (Brightness + Volume fluid tracks + Live Activity Pill)
    let ctrl = CGRect(x: pop.minX + 18, y: hdr.maxY + 12, width: pop.width - 36, height: 256)
    drawGlassCard(ctx, rect: ctrl, radius: 16, fillAlpha: 0.72)

    // Brightness row
    drawSFSymbol(ctx, name: "sun.max.fill", center: CGPoint(x: ctrl.minX + 26, y: ctrl.minY + 26), pointSize: 15, color: Palette.yellowBright)
    drawText(ctx, "Brightness", in: CGRect(x: ctrl.minX + 44, y: ctrl.minY + 17, width: 120, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
    _ = drawPillBadge(ctx, text: "Built-in", origin: CGPoint(x: ctrl.minX + 124, y: ctrl.minY + 15), height: 22, horizontalPadding: 9, fontSize: 11, weight: .semibold, tint: Palette.yellow, fillAlpha: 0.14, borderAlpha: 0.35, textColor: Palette.yellowBright)
    drawText(ctx, "75%", in: CGRect(x: ctrl.maxX - 70, y: ctrl.minY + 17, width: 54, height: 20), size: 13, weight: .bold, color: Palette.yellowBright, align: .right, mono: true)

    let bTrack = CGRect(x: ctrl.minX + 16, y: ctrl.minY + 46, width: ctrl.width - 32, height: 24)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(bTrack, radius: 12))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.fillPath()
    let bFill = CGRect(x: bTrack.minX, y: bTrack.minY, width: bTrack.width * 0.75, height: bTrack.height)
    fillLinearGradient(ctx, path: roundedRectPath(bFill, radius: 12), colors: [Palette.yellow, Palette.yellowBright], locations: [0, 1], start: CGPoint(x: bFill.minX, y: bFill.minY), end: CGPoint(x: bFill.maxX, y: bFill.minY))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    ctx.fillEllipse(in: CGRect(x: bFill.maxX - 18, y: bFill.midY - 8, width: 16, height: 16))
    ctx.restoreGState()

    // Volume row
    drawSFSymbol(ctx, name: "speaker.wave.2.fill", center: CGPoint(x: ctrl.minX + 26, y: ctrl.minY + 104), pointSize: 15, color: Palette.cyanBright)
    drawText(ctx, "Volume", in: CGRect(x: ctrl.minX + 44, y: ctrl.minY + 95, width: 100, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
    _ = drawPillBadge(ctx, text: "Mute", origin: CGPoint(x: ctrl.minX + 106, y: ctrl.minY + 93), height: 22, horizontalPadding: 9, fontSize: 11, weight: .semibold, tint: Palette.cyan, fillAlpha: 0.14, borderAlpha: 0.35, textColor: Palette.cyanBright)
    drawText(ctx, "62%", in: CGRect(x: ctrl.maxX - 70, y: ctrl.minY + 95, width: 54, height: 20), size: 13, weight: .bold, color: Palette.cyanBright, align: .right, mono: true)

    let vTrack = CGRect(x: ctrl.minX + 16, y: ctrl.minY + 124, width: ctrl.width - 32, height: 24)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(vTrack, radius: 12))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.fillPath()
    let vFill = CGRect(x: vTrack.minX, y: vTrack.minY, width: vTrack.width * 0.62, height: vTrack.height)
    fillLinearGradient(ctx, path: roundedRectPath(vFill, radius: 12), colors: [Palette.cyan, Palette.cyanBright], locations: [0, 1], start: CGPoint(x: vFill.minX, y: vFill.minY), end: CGPoint(x: vFill.maxX, y: vFill.minY))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    ctx.fillEllipse(in: CGRect(x: vFill.maxX - 18, y: vFill.midY - 8, width: 16, height: 16))
    ctx.restoreGState()

    // Live Activity Pill (illuminated green during seek)
    let pill = CGRect(x: ctrl.minX + 16, y: ctrl.minY + 178, width: ctrl.width - 32, height: 52)
    drawGlassCard(ctx, rect: pill, radius: 26, tint: Palette.green, fillAlpha: 0.72)
    drawSFSymbol(ctx, name: "goforward.10", center: CGPoint(x: pill.minX + 28, y: pill.midY), pointSize: 17, color: Palette.greenBright)
    drawText(ctx, "Forward +10s", in: CGRect(x: pill.minX + 50, y: pill.midY - 10, width: 200, height: 20), size: 13.5, weight: .bold, color: Palette.textPrimary)
    drawText(ctx, "Bottom Media", in: CGRect(x: pill.maxX - 126, y: pill.midY - 9, width: 108, height: 18), size: 11.5, weight: .semibold, color: Palette.greenBright, align: .right)

    // 3. Quick Controls Card
    let qk = CGRect(x: pop.minX + 18, y: ctrl.maxY + 12, width: pop.width - 36, height: 158)
    drawGlassCard(ctx, rect: qk, radius: 16, fillAlpha: 0.72)
    drawText(ctx, "HUD Mode", in: CGRect(x: qk.minX + 16, y: qk.minY + 18, width: 100, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
    let segRect = CGRect(x: qk.maxX - 210, y: qk.minY + 14, width: 194, height: 28)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(segRect, radius: 9))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.fillPath()
    let activeSeg = CGRect(x: segRect.minX + 66, y: segRect.minY + 3, width: 62, height: 22)
    ctx.addPath(roundedRectPath(activeSeg, radius: 7))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawCenteredText(ctx, "Full", center: CGPoint(x: segRect.minX + 33, y: segRect.midY), maxWidth: 60, size: 12, weight: .medium, color: Palette.textSecondary)
    drawCenteredText(ctx, "Minimal", center: CGPoint(x: segRect.minX + 97, y: segRect.midY), maxWidth: 60, size: 12, weight: .bold, color: Palette.textPrimary)
    drawCenteredText(ctx, "Hidden", center: CGPoint(x: segRect.minX + 161, y: segRect.midY), maxWidth: 60, size: 12, weight: .medium, color: Palette.textSecondary)

    for (idx, (label, on)) in [("Double-tap to seek", true), ("Launch at Login", true)].enumerated() {
        let ry = qk.minY + 62 + CGFloat(idx) * 44
        drawText(ctx, label, in: CGRect(x: qk.minX + 16, y: ry + 4, width: 220, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
        let tr = CGRect(x: qk.maxX - 54, y: ry + 2, width: 38, height: 22)
        ctx.saveGState()
        ctx.addPath(roundedRectPath(tr, radius: 11))
        ctx.setFillColor((on ? Palette.cyan : NSColor.white.withAlphaComponent(0.2)).cgColor)
        ctx.fillPath()
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: tr.maxX - 19, y: tr.minY + 3, width: 16, height: 16))
        ctx.restoreGState()
    }

    // 4. Collapsed Disclosures
    var dy = qk.maxY + 12
    for (title, icon) in [
        ("Customize Top Buttons", "square.grid.2x2"),
        ("Edge Sizes & Sensitivity", "slider.horizontal.3"),
        ("Palm Calibration & Diagnostics", "waveform.path.ecg")
    ] {
        let dr = CGRect(x: pop.minX + 18, y: dy, width: pop.width - 36, height: 48)
        drawGlassCard(ctx, rect: dr, radius: 14, fillAlpha: 0.65)
        drawSFSymbol(ctx, name: icon, center: CGPoint(x: dr.minX + 24, y: dr.midY), pointSize: 13.5, color: Palette.textSecondary)
        drawText(ctx, title, in: CGRect(x: dr.minX + 42, y: dr.midY - 9, width: 270, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)
        drawSFSymbol(ctx, name: "chevron.right", center: CGPoint(x: dr.maxX - 22, y: dr.midY), pointSize: 11, color: Palette.textMuted)
        dy += 58
    }

    // Footer
    drawText(ctx, "PadFlow v1.0.0 · Active", in: CGRect(x: pop.minX + 22, y: pop.maxY - 40, width: 220, height: 20), size: 12, weight: .medium, color: Palette.textMuted)
    drawText(ctx, "Quit PadFlow", in: CGRect(x: pop.maxX - 130, y: pop.maxY - 40, width: 108, height: 20), size: 12, weight: .semibold, color: Palette.textSecondary, align: .right)

    // ---------------------------------------------------------
    // RIGHT TOP: Minimal Per-Side Contextual Edge HUD Pills
    // ---------------------------------------------------------
    drawText(ctx, "MINIMAL PER-SIDE CONTEXTUAL EDGE HUD", in: CGRect(x: 560, y: 122, width: 620, height: 20), size: 12, weight: .bold, color: Palette.orangeBright, mono: true)

    let stageRect = CGRect(x: 560, y: 148, width: 984, height: 394)
    drawGlassCard(ctx, rect: stageRect, radius: 22, tint: nil, fillAlpha: 0.45)

    // Mini desktop screen perimeter inside stageRect
    let screenFrame = CGRect(x: 604, y: 174, width: 896, height: 342)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(screenFrame, radius: 18))
    ctx.setFillColor(NSColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 0.55).cgColor)
    ctx.fillPath()
    ctx.setLineWidth(1.2)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    drawCenteredText(ctx, "Contextual Pill Appears Only on the Active Screen Edge", center: CGPoint(x: screenFrame.midX, y: screenFrame.midY - 8), maxWidth: 460, size: 16, weight: .semibold, color: Palette.textSecondary)
    drawCenteredText(ctx, "Left → Brightness · Right → Volume · Top → Action · Bottom → Media", center: CGPoint(x: screenFrame.midX, y: screenFrame.midY + 18), maxWidth: 520, size: 13, weight: .medium, color: Palette.textMuted)

    // Left Pill (Brightness 74x148)
    let leftPill = CGRect(x: screenFrame.minX + 24, y: screenFrame.midY - 74, width: 74, height: 148)
    drawGlassCard(ctx, rect: leftPill, radius: 22, tint: Palette.yellow, fillAlpha: 0.85)
    drawSFSymbol(ctx, name: "sun.max.fill", center: CGPoint(x: leftPill.midX, y: leftPill.minY + 24), pointSize: 16, color: Palette.yellowBright)
    let lBarBg = CGRect(x: leftPill.midX - 5, y: leftPill.minY + 42, width: 10, height: 72)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(lBarBg, radius: 5))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.fillPath()
    let lBarFill = CGRect(x: lBarBg.minX, y: lBarBg.maxY - 54, width: 10, height: 54)
    ctx.addPath(roundedRectPath(lBarFill, radius: 5))
    ctx.setFillColor(Palette.yellowBright.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawCenteredText(ctx, "75%", center: CGPoint(x: leftPill.midX, y: leftPill.maxY - 18), maxWidth: 64, size: 12.5, weight: .bold, color: Palette.textPrimary, mono: true)

    // Right Pill (Volume 74x148)
    let rightPill = CGRect(x: screenFrame.maxX - 98, y: screenFrame.midY - 74, width: 74, height: 148)
    drawGlassCard(ctx, rect: rightPill, radius: 22, tint: Palette.cyan, fillAlpha: 0.85)
    drawSFSymbol(ctx, name: "speaker.wave.2.fill", center: CGPoint(x: rightPill.midX, y: rightPill.minY + 24), pointSize: 16, color: Palette.cyanBright)
    let rBarBg = CGRect(x: rightPill.midX - 5, y: rightPill.minY + 42, width: 10, height: 72)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(rBarBg, radius: 5))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.fillPath()
    let rBarFill = CGRect(x: rBarBg.minX, y: rBarBg.maxY - 45, width: 10, height: 45)
    ctx.addPath(roundedRectPath(rBarFill, radius: 5))
    ctx.setFillColor(Palette.cyanBright.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawCenteredText(ctx, "62%", center: CGPoint(x: rightPill.midX, y: rightPill.maxY - 18), maxWidth: 64, size: 12.5, weight: .bold, color: Palette.textPrimary, mono: true)

    // Top Pill (260x44)
    let topPill = CGRect(x: screenFrame.midX - 130, y: screenFrame.minY + 20, width: 260, height: 44)
    drawGlassCard(ctx, rect: topPill, radius: 22, tint: Palette.orange, fillAlpha: 0.85)
    drawSFSymbol(ctx, name: "camera.viewfinder", center: CGPoint(x: topPill.minX + 26, y: topPill.midY), pointSize: 15, color: Palette.orangeBright)
    drawText(ctx, "Release: Screenshot", in: CGRect(x: topPill.minX + 46, y: topPill.midY - 9, width: 196, height: 20), size: 13.5, weight: .semibold, color: Palette.textPrimary)

    // Bottom Pill (296x46)
    let botPill = CGRect(x: screenFrame.midX - 148, y: screenFrame.maxY - 66, width: 296, height: 46)
    drawGlassCard(ctx, rect: botPill, radius: 23, tint: Palette.green, fillAlpha: 0.85)
    drawSFSymbol(ctx, name: "forward.end.fill", center: CGPoint(x: botPill.minX + 28, y: botPill.midY), pointSize: 15, color: Palette.greenBright)
    drawText(ctx, "Release for Next ⏭", in: CGRect(x: botPill.minX + 52, y: botPill.midY - 9, width: 220, height: 20), size: 14, weight: .bold, color: Palette.textPrimary)

    // ---------------------------------------------------------
    // RIGHT BOTTOM: Harmonized Full Pad Map HUD (548x278)
    // ---------------------------------------------------------
    drawText(ctx, "FULL PAD MAP HUD (548×278)", in: CGRect(x: 560, y: 566, width: 420, height: 20), size: 12, weight: .bold, color: Palette.greenBright, mono: true)

    let fullHudContainer = CGRect(x: 560, y: 592, width: 984, height: 350)
    drawGlassCard(ctx, rect: fullHudContainer, radius: 22, tint: nil, fillAlpha: 0.45)

    let fh = CGRect(x: 778, y: 628, width: 548, height: 278)
    drawGlassCard(ctx, rect: fh, radius: 24, tint: nil, fillAlpha: 0.88)

    // Top 5 buttons inside Full HUD
    let fTopY = fh.minY + 14
    let fBtnW = (fh.width - 28 - 24) / 5.0
    let fBtns = [("Notes", "note.text", false), ("Screenshot", "camera.viewfinder", true), ("Mission", "rectangle.3.group", false), ("Play/Pause", "playpause.fill", false), ("Mute", "speaker.slash.fill", false)]
    for (i, (lbl, sym, active)) in fBtns.enumerated() {
        let bx = fh.minX + 14 + CGFloat(i) * (fBtnW + 6)
        let br = CGRect(x: bx, y: fTopY, width: fBtnW, height: 42)
        drawGlassCard(ctx, rect: br, radius: 11, tint: active ? Palette.orange : nil, fillAlpha: active ? 0.90 : 0.55)
        drawSFSymbol(ctx, name: sym, center: CGPoint(x: br.midX, y: br.minY + 14), pointSize: 12, color: active ? Palette.orangeBright : Palette.textPrimary)
        drawCenteredText(ctx, lbl, center: CGPoint(x: br.midX, y: br.maxY - 10), maxWidth: br.width - 4, size: 10, weight: .semibold, color: active ? Palette.orangeBright : Palette.textSecondary)
    }

    // Left slider well (Brightness)
    let fLeftWell = CGRect(x: fh.minX + 14, y: fTopY + 50, width: 46, height: 148)
    drawGlassCard(ctx, rect: fLeftWell, radius: 12, tint: Palette.yellow, fillAlpha: 0.65)
    drawSFSymbol(ctx, name: "sun.max.fill", center: CGPoint(x: fLeftWell.midX, y: fLeftWell.minY + 18), pointSize: 13, color: Palette.yellowBright)
    let flBar = CGRect(x: fLeftWell.midX - 4, y: fLeftWell.minY + 34, width: 8, height: 86)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(flBar, radius: 4))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.fillPath()
    ctx.addPath(roundedRectPath(CGRect(x: flBar.minX, y: flBar.maxY - 64, width: 8, height: 64), radius: 4))
    ctx.setFillColor(Palette.yellowBright.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawCenteredText(ctx, "75%", center: CGPoint(x: fLeftWell.midX, y: fLeftWell.maxY - 13), maxWidth: 44, size: 10.5, weight: .bold, color: Palette.textPrimary, mono: true)

    // Right slider well (Volume)
    let fRightWell = CGRect(x: fh.maxX - 60, y: fTopY + 50, width: 46, height: 148)
    drawGlassCard(ctx, rect: fRightWell, radius: 12, tint: Palette.cyan, fillAlpha: 0.65)
    drawSFSymbol(ctx, name: "speaker.wave.2.fill", center: CGPoint(x: fRightWell.midX, y: fRightWell.minY + 18), pointSize: 13, color: Palette.cyanBright)
    let frBar = CGRect(x: fRightWell.midX - 4, y: fRightWell.minY + 34, width: 8, height: 86)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(frBar, radius: 4))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.fillPath()
    ctx.addPath(roundedRectPath(CGRect(x: frBar.minX, y: frBar.maxY - 54, width: 8, height: 54), radius: 4))
    ctx.setFillColor(Palette.cyanBright.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    drawCenteredText(ctx, "62%", center: CGPoint(x: fRightWell.midX, y: fRightWell.maxY - 13), maxWidth: 44, size: 10.5, weight: .bold, color: Palette.textPrimary, mono: true)

    // Center well
    let fCenter = CGRect(x: fLeftWell.maxX + 10, y: fTopY + 50, width: fRightWell.minX - fLeftWell.maxX - 20, height: 148)
    drawGlassCard(ctx, rect: fCenter, radius: 14, tint: nil, fillAlpha: 0.55)
    drawCenteredText(ctx, "Screenshot (⇧⌘4)", center: CGPoint(x: fCenter.midX, y: fCenter.midY - 8), maxWidth: 340, size: 16, weight: .bold, color: Palette.orangeBright)
    drawCenteredText(ctx, "Release to capture · Lift outside to cancel", center: CGPoint(x: fCenter.midX, y: fCenter.midY + 16), maxWidth: 360, size: 12, weight: .medium, color: Palette.textSecondary)

    // Bottom Media Bar inside Full HUD
    let fBot = CGRect(x: fh.minX + 14, y: fh.maxY - 54, width: fh.width - 28, height: 40)
    drawGlassCard(ctx, rect: fBot, radius: 12, tint: Palette.green, fillAlpha: 0.65)
    drawSFSymbol(ctx, name: "backward.fill", center: CGPoint(x: fBot.minX + 24, y: fBot.midY), pointSize: 12, color: Palette.greenBright)
    drawText(ctx, "Rewind / Prev", in: CGRect(x: fBot.minX + 42, y: fBot.midY - 8, width: 130, height: 18), size: 12, weight: .semibold, color: Palette.textPrimary)
    drawCenteredText(ctx, "Universal Media Bar", center: CGPoint(x: fBot.midX, y: fBot.midY), maxWidth: 160, size: 11.5, weight: .medium, color: Palette.textMuted)
    drawText(ctx, "Forward / Next", in: CGRect(x: fBot.maxX - 172, y: fBot.midY - 8, width: 130, height: 18), size: 12, weight: .semibold, color: Palette.textPrimary, align: .right)
    drawSFSymbol(ctx, name: "forward.fill", center: CGPoint(x: fBot.maxX - 24, y: fBot.midY), pointSize: 12, color: Palette.greenBright)

    try savePNG(ctx, to: docsImagesDir.appendingPathComponent("hud-and-popover-preview.png"))
}

print("Generated all PadFlow assets in Assets/ and docs/images/.")
