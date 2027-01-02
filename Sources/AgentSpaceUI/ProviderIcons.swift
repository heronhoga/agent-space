import AgentCore
import AppKit
import SwiftUI

public enum ProviderIcons {
    public struct BrandColors {
        public let tileBg: CGColor
        public let primaryGlyph: CGColor
        public let accentGlyph: CGColor
        public let borderRing: CGColor
    }

    public static func brandColors(for provider: AgentProvider) -> BrandColors {
        switch provider {
        case .claude:
            // Terracotta tile (#BE4F2A) with warm cream sunburst (#FFFBF7) -> 4.71:1 contrast.
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.745, green: 0.310, blue: 0.165, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 1.000, green: 0.984, blue: 0.969, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 1.000, green: 0.984, blue: 0.969, alpha: 1.0),
                borderRing: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            )
        case .openai:
            // OpenAI emerald tile (#0D8266) with crisp white hexagonal knot (#FFFFFF) -> 4.77:1 contrast.
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.051, green: 0.510, blue: 0.400, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                borderRing: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            )
        case .antigravity:
            // White tile (#FFFFFF) showcasing the official multi-color Antigravity arch gradient.
            return BrandColors(
                tileBg: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 0.259, green: 0.522, blue: 0.957, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 0.969, green: 0.388, blue: 0.247, alpha: 1.0),
                borderRing: CGColor(srgbRed: 0.059, green: 0.090, blue: 0.165, alpha: 0.16)
            )
        case .gemini:
            // Deep indigo-violet tile (#5542DC) with white 4-point star (#FFFFFF, 6.56:1).
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.333, green: 0.259, blue: 0.863, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 0.878, green: 0.949, blue: 0.996, alpha: 1.0),
                borderRing: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            )
        case .aider:
            // Forest terminal tile (#14532D) with bright terminal green >_ (#4ADE80, 5.23:1).
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.078, green: 0.325, blue: 0.176, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 0.290, green: 0.871, blue: 0.502, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 0.733, green: 0.969, blue: 0.816, alpha: 1.0),
                borderRing: CGColor(srgbRed: 0.290, green: 0.871, blue: 0.502, alpha: 0.35)
            )
        case .cursor:
            // Charcoal slate tile (#1E293B) with white cube (#F8FAFC, 13.98:1) and sky facet (#38BDF8, 6.83:1).
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.118, green: 0.161, blue: 0.231, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 0.220, green: 0.741, blue: 0.973, alpha: 1.0),
                borderRing: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            )
        case .custom:
            // Cool slate tile (#334155) with crisp white prompt (#F8FAFC, 9.90:1).
            return BrandColors(
                tileBg: CGColor(srgbRed: 0.200, green: 0.255, blue: 0.333, alpha: 1.0),
                primaryGlyph: CGColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0),
                accentGlyph: CGColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 1.0),
                borderRing: CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            )
        }
    }

    private static let imageCacheLock = NSLock()
    private static var brandBadgeCache: [String: NSImage] = [:]

    public static func brandBadgeImage(for provider: AgentProvider, size: CGFloat) -> NSImage {
        let roundedSize = round(size * 2.0) / 2.0
        let cacheKey = "\(provider.identifier)@\(roundedSize)"
        imageCacheLock.lock()
        if let cached = brandBadgeCache[cacheKey] {
            imageCacheLock.unlock()
            return cached
        }
        imageCacheLock.unlock()

        let colors = brandColors(for: provider)
        let img = NSImage(size: NSSize(width: roundedSize, height: roundedSize), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let radius = round(roundedSize * 0.24 * 2.0) / 2.0
            let tilePath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(tilePath)
            ctx.setFillColor(colors.tileBg)
            ctx.fillPath()

            let strokeRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let strokePath = CGPath(roundedRect: strokeRect, cornerWidth: max(2, radius - 0.5), cornerHeight: max(2, radius - 0.5), transform: nil)
            ctx.addPath(strokePath)
            ctx.setStrokeColor(colors.borderRing)
            ctx.setLineWidth(1.0)
            ctx.strokePath()

            let inset = provider == .antigravity ? roundedSize * 0.13 : roundedSize * 0.16
            let glyphRect = rect.insetBy(dx: inset, dy: inset)
            drawProvider(
                provider,
                in: ctx,
                rect: glyphRect,
                primaryColor: colors.primaryGlyph,
                accentColor: colors.accentGlyph,
                useBrandGradient: true
            )
            return true
        }
        img.isTemplate = false

        imageCacheLock.lock()
        if brandBadgeCache.count > 128 {
            brandBadgeCache.removeAll(keepingCapacity: true)
        }
        brandBadgeCache[cacheKey] = img
        imageCacheLock.unlock()
        return img
    }

    public static func nsImage(
        for provider: AgentProvider,
        size: CGFloat,
        color: NSColor? = nil,
        isTemplate: Bool = false
    ) -> NSImage {
        if !isTemplate && color == nil {
            return brandBadgeImage(for: provider, size: size)
        }
        let resolved = (color ?? .labelColor).cgColor
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawProvider(provider, in: ctx, rect: rect, primaryColor: resolved, accentColor: resolved)
            return true
        }
        img.isTemplate = isTemplate
        return img
    }

    // Exact three-tier stacked capsule brand mark palette from agent-space_logo.png.
    private static let logoSky = CGColor(srgbRed: 0.596, green: 0.808, blue: 0.996, alpha: 1.0)  // #98CEFE
    private static let logoAqua = CGColor(srgbRed: 0.537, green: 1.000, blue: 0.945, alpha: 1.0) // #89FFF1

    public static func appBarNSImage(
        size: CGFloat = 18,
        color: NSColor = .labelColor,
        isTemplate: Bool = true,
        colorful: Bool? = nil
    ) -> NSImage {
        let useColor = colorful ?? !isTemplate
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawAppTouchBarGlyph(in: ctx, rect: rect, color: color.cgColor, colorfulChips: useColor)
            return true
        }
        img.isTemplate = isTemplate
        return img
    }

    public static func appBundleIconNSImage(size: CGFloat = 40) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawAppBundleIcon(in: ctx, size: min(rect.width, rect.height))
            return true
        }
        img.isTemplate = false
        return img
    }

    public static func writeAppBundleIconPNG(to url: URL, pointSize: Int, scaleFactor: Int = 1) throws {
        if let pngData = appBundleIconPNGData(pointSize: pointSize, scaleFactor: scaleFactor) {
            try pngData.write(to: url, options: .atomic)
        }
    }

    public static func appBundleIconPNGData(pointSize: Int, scaleFactor: Int = 1) -> Data? {
        let pixelSize = pointSize * scaleFactor
        let s = CGFloat(pixelSize)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: pixelSize, height: pixelSize)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let ctx = NSGraphicsContext.current?.cgContext {
            drawAppBundleIcon(in: ctx, size: s)
        }
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .png, properties: [:])
    }

    public static func writeAppBundleICNS(to url: URL) throws {
        let entries: [(String, Int, Int)] = [
            ("icp4", 16, 1),
            ("ic11", 16, 2),
            ("icp5", 32, 1),
            ("ic12", 32, 2),
            ("ic07", 128, 1),
            ("ic13", 128, 2),
            ("ic08", 256, 1),
            ("ic14", 256, 2),
            ("ic09", 512, 1),
            ("ic10", 512, 2)
        ]

        var body = Data()
        for (tag, pts, scale) in entries {
            guard let png = appBundleIconPNGData(pointSize: pts, scaleFactor: scale),
                  let tagData = tag.data(using: .ascii),
                  tagData.count == 4 else { continue }
            var chunkLength = UInt32(8 + png.count).bigEndian
            body.append(tagData)
            withUnsafeBytes(of: &chunkLength) { body.append(contentsOf: $0) }
            body.append(png)
        }

        var icns = Data()
        icns.append(contentsOf: [0x69, 0x63, 0x6E, 0x73]) // "icns"
        var totalLength = UInt32(8 + body.count).bigEndian
        withUnsafeBytes(of: &totalLength) { icns.append(contentsOf: $0) }
        icns.append(body)

        try icns.write(to: url, options: .atomic)
    }

    private static func drawAppBundleIcon(in ctx: CGContext, size s: CGFloat) {
        let inset = s * 0.098
        let tileRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let radius = tileRect.width * 0.225

        let tilePath = CGPath(roundedRect: tileRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bgColors: [CGColor] = [
            CGColor(srgbRed: 0.059, green: 0.106, blue: 0.176, alpha: 1.0), // #0F1B2D
            CGColor(srgbRed: 0.086, green: 0.153, blue: 0.251, alpha: 1.0)  // #162740
        ]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
                end: CGPoint(x: tileRect.midX, y: tileRect.minY),
                options: []
            )
        } else {
            ctx.setFillColor(bgColors[0])
            ctx.fill(tileRect)
        }
        ctx.restoreGState()

        ctx.addPath(tilePath)
        ctx.setStrokeColor(CGColor(srgbRed: 0.169, green: 0.267, blue: 0.400, alpha: 1.0)) // #2B4466
        ctx.setLineWidth(max(1.0, s * 0.018))
        ctx.strokePath()

        // Proportions normalized directly from the 3-tier stacked capsule mark (262x244 stack in agent-space_logo.png).
        // CoreGraphics bitmap coordinates are unflipped (y=0 at bottom, y=maxY at top).
        let unit = (tileRect.width * 0.72) / 262.0
        let stackH = 244.0 * unit
        let pillH = 72.0 * unit
        let gap = 14.0 * unit
        let bottomY = tileRect.midY - stackH / 2.0
        let midY = bottomY + pillH + gap
        let topY = midY + pillH + gap

        let tiers: [(width: CGFloat, y: CGFloat, color: CGColor)] = [
            (110.0 * unit, topY, logoSky),    // Top short sky capsule (#98CEFE)
            (181.0 * unit, midY, logoAqua),   // Middle aqua mint capsule (#89FFF1)
            (262.0 * unit, bottomY, logoSky)  // Bottom wide sky capsule (#98CEFE)
        ]

        let pillRadius = pillH / 2.0
        for tier in tiers {
            let rect = CGRect(
                x: tileRect.midX - tier.width / 2.0,
                y: tier.y,
                width: tier.width,
                height: pillH
            )
            let path = CGPath(roundedRect: rect, cornerWidth: pillRadius, cornerHeight: pillRadius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(tier.color)
            ctx.fillPath()
        }
    }

    private static func drawAppTouchBarGlyph(in ctx: CGContext, rect: CGRect, color: CGColor, colorfulChips: Bool) {
        ctx.saveGState()
        let scale = min(rect.width, rect.height) / 24.0
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: scale, y: scale)

        // Three-tier stacked capsule pyramid in unflipped 24x24 space (top tier at higher y).
        let pills: [(CGRect, CGColor)] = [
            (CGRect(x: 7.59, y: 16.01, width: 8.82, height: 5.77), colorfulChips ? logoSky : color),
            (CGRect(x: 4.75, y: 9.11, width: 14.51, height: 5.77), colorfulChips ? logoAqua : color),
            (CGRect(x: 1.50, y: 2.22, width: 21.00, height: 5.77), colorfulChips ? logoSky : color)
        ]

        for (pillRect, fillColor) in pills {
            let r = min(pillRect.width, pillRect.height) / 2.0
            let path = CGPath(roundedRect: pillRect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(fillColor)
            ctx.fillPath()
        }

        ctx.restoreGState()
    }

    private static func drawProvider(
        _ provider: AgentProvider,
        in ctx: CGContext,
        rect: CGRect,
        primaryColor: CGColor,
        accentColor: CGColor,
        useBrandGradient: Bool = false
    ) {
        ctx.saveGState()
        let scale = min(rect.width, rect.height) / 24.0
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: scale, y: -scale)

        ctx.setStrokeColor(primaryColor)
        ctx.setFillColor(primaryColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch provider {
        case .claude:
            drawClaudeSunburst(in: ctx, color: primaryColor)
        case .openai:
            drawOpenAIKnot(in: ctx, color: primaryColor)
        case .antigravity:
            drawAntigravityArch(in: ctx, primary: primaryColor, useBrandGradient: useBrandGradient)
        case .gemini:
            drawGeminiDiamond(in: ctx, color: primaryColor)
        case .aider:
            drawAiderPrompt(in: ctx, primary: primaryColor, accent: accentColor)
        case .cursor:
            drawCursorCube(in: ctx, primary: primaryColor, accent: accentColor)
        case .custom:
            drawGenericTerminal(in: ctx, color: primaryColor)
        }

        ctx.restoreGState()
    }

    private static func drawClaudeSunburst(in ctx: CGContext, color: CGColor) {
        let cx: CGFloat = 12.0
        let cy: CGFloat = 12.0
        let rays = 12
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(2.05)

        for i in 0..<rays {
            let angle = (CGFloat(i) * (2.0 * .pi / CGFloat(rays))) - (.pi / 12.0)
            let innerR: CGFloat = 2.7
            let outerR: CGFloat = (i % 2 == 0) ? 9.8 : 8.2
            let x1 = cx + cos(angle) * innerR
            let y1 = cy + sin(angle) * innerR
            let x2 = cx + cos(angle) * outerR
            let y2 = cy + sin(angle) * outerR
            ctx.move(to: CGPoint(x: x1, y: y1))
            ctx.addLine(to: CGPoint(x: x2, y: y2))
        }
        ctx.strokePath()
        ctx.fillEllipse(in: CGRect(x: cx - 1.5, y: cy - 1.5, width: 3.0, height: 3.0))
    }

    private static func drawOpenAIKnot(in ctx: CGContext, color: CGColor) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.85)
        for i in 0..<6 {
            ctx.saveGState()
            ctx.translateBy(x: 12.0, y: 12.0)
            ctx.rotate(by: CGFloat(i) * (.pi / 3.0))
            let loopRect = CGRect(x: -2.4, y: -9.2, width: 6.4, height: 10.6)
            let path = CGPath(roundedRect: loopRect, cornerWidth: 3.2, cornerHeight: 3.2, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    private static func drawAntigravityArch(in ctx: CGContext, primary: CGColor, useBrandGradient: Bool) {
        // Official Google Antigravity organic arch silhouette in a 24x24 box (top y=1.6, bottom y=22.4).
        let arch = CGMutablePath()
        arch.move(to: CGPoint(x: 12.0, y: 1.6))
        // Right outer flank down to the flared right foot
        arch.addCurve(
            to: CGPoint(x: 18.8, y: 12.8),
            control1: CGPoint(x: 15.6, y: 1.6),
            control2: CGPoint(x: 17.5, y: 7.4)
        )
        arch.addCurve(
            to: CGPoint(x: 23.0, y: 20.6),
            control1: CGPoint(x: 19.9, y: 16.8),
            control2: CGPoint(x: 21.4, y: 19.1)
        )
        // Rounded right foot tip
        arch.addCurve(
            to: CGPoint(x: 21.1, y: 22.2),
            control1: CGPoint(x: 23.8, y: 21.6),
            control2: CGPoint(x: 22.8, y: 22.6)
        )
        // Right inner leg up to the smooth inner arch crown
        arch.addCurve(
            to: CGPoint(x: 16.2, y: 16.2),
            control1: CGPoint(x: 19.4, y: 21.7),
            control2: CGPoint(x: 17.6, y: 19.0)
        )
        arch.addCurve(
            to: CGPoint(x: 12.0, y: 12.6),
            control1: CGPoint(x: 14.9, y: 13.7),
            control2: CGPoint(x: 13.6, y: 12.6)
        )
        // Left inner arch down to the rounded left foot tip
        arch.addCurve(
            to: CGPoint(x: 7.8, y: 16.2),
            control1: CGPoint(x: 10.4, y: 12.6),
            control2: CGPoint(x: 9.1, y: 13.7)
        )
        arch.addCurve(
            to: CGPoint(x: 2.9, y: 22.2),
            control1: CGPoint(x: 6.4, y: 19.0),
            control2: CGPoint(x: 4.6, y: 21.7)
        )
        arch.addCurve(
            to: CGPoint(x: 1.0, y: 20.6),
            control1: CGPoint(x: 1.2, y: 22.6),
            control2: CGPoint(x: 0.2, y: 21.6)
        )
        // Left outer flank back up to the rounded apex
        arch.addCurve(
            to: CGPoint(x: 5.2, y: 12.8),
            control1: CGPoint(x: 2.6, y: 19.1),
            control2: CGPoint(x: 4.1, y: 16.8)
        )
        arch.addCurve(
            to: CGPoint(x: 12.0, y: 1.6),
            control1: CGPoint(x: 6.5, y: 7.4),
            control2: CGPoint(x: 8.4, y: 1.6)
        )
        arch.closeSubpath()

        guard useBrandGradient else {
            ctx.addPath(arch)
            ctx.setFillColor(primary)
            ctx.fillPath()
            return
        }

        ctx.saveGState()
        ctx.addPath(arch)
        ctx.clip()

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // Base Google Blue field across legs and lower center arch.
        let blueColors: [CGColor] = [
            CGColor(srgbRed: 0.165, green: 0.490, blue: 0.996, alpha: 1.0), // #2A7DFE
            CGColor(srgbRed: 0.255, green: 0.576, blue: 1.000, alpha: 1.0), // #4193FF
            CGColor(srgbRed: 0.365, green: 0.678, blue: 1.000, alpha: 1.0)  // #5DADFF
        ]
        if let baseGrad = CGGradient(colorsSpace: colorSpace, colors: blueColors as CFArray, locations: [0.0, 0.58, 1.0]) {
            ctx.drawLinearGradient(
                baseGrad,
                start: CGPoint(x: 12.0, y: 10.0),
                end: CGPoint(x: 12.0, y: 22.8),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        func drawGlow(center: CGPoint, radius: CGFloat, colors: [CGColor], locations: [CGFloat]) {
            if let grad = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations) {
                ctx.drawRadialGradient(
                    grad,
                    startCenter: center,
                    startRadius: 0.0,
                    endCenter: center,
                    endRadius: radius,
                    options: []
                )
            }
        }

        // Upper-left Google Green lobe (#34A853 -> #6CC84E) blending into blue.
        drawGlow(
            center: CGPoint(x: 7.2, y: 7.6),
            radius: 7.8,
            colors: [
                CGColor(srgbRed: 0.235, green: 0.725, blue: 0.345, alpha: 0.98),
                CGColor(srgbRed: 0.376, green: 0.776, blue: 0.376, alpha: 0.68),
                CGColor(srgbRed: 0.204, green: 0.659, blue: 0.588, alpha: 0.0)
            ],
            locations: [0.0, 0.48, 1.0]
        )

        // Upper-right Google Red-Orange lobe (#F24938 -> #F96B3D) blending smoothly toward blue.
        drawGlow(
            center: CGPoint(x: 15.6, y: 4.8),
            radius: 9.0,
            colors: [
                CGColor(srgbRed: 0.957, green: 0.286, blue: 0.220, alpha: 0.98),
                CGColor(srgbRed: 0.941, green: 0.365, blue: 0.322, alpha: 0.70),
                CGColor(srgbRed: 0.620, green: 0.400, blue: 0.680, alpha: 0.0)
            ],
            locations: [0.0, 0.46, 1.0]
        )

        // Top-left Google Yellow-Gold glow (#FBBC05 -> #F8B617).
        drawGlow(
            center: CGPoint(x: 10.2, y: 2.6),
            radius: 6.8,
            colors: [
                CGColor(srgbRed: 0.984, green: 0.737, blue: 0.020, alpha: 0.95),
                CGColor(srgbRed: 0.922, green: 0.745, blue: 0.141, alpha: 0.52),
                CGColor(srgbRed: 0.565, green: 0.761, blue: 0.282, alpha: 0.0)
            ],
            locations: [0.0, 0.48, 1.0]
        )

        // Warm orange apex bridge (#FF7D24) uniting yellow and red across the top dome.
        drawGlow(
            center: CGPoint(x: 12.6, y: 2.1),
            radius: 5.2,
            colors: [
                CGColor(srgbRed: 1.000, green: 0.502, blue: 0.145, alpha: 0.92),
                CGColor(srgbRed: 0.980, green: 0.439, blue: 0.196, alpha: 0.45),
                CGColor(srgbRed: 0.957, green: 0.286, blue: 0.220, alpha: 0.0)
            ],
            locations: [0.0, 0.52, 1.0]
        )

        ctx.restoreGState()
    }

    private static func drawGeminiDiamond(in ctx: CGContext, color: CGColor) {
        ctx.setFillColor(color)
        let star = CGMutablePath()
        star.move(to: CGPoint(x: 12.0, y: 2.0))
        star.addQuadCurve(to: CGPoint(x: 22.0, y: 12.0), control: CGPoint(x: 12.4, y: 11.6))
        star.addQuadCurve(to: CGPoint(x: 12.0, y: 22.0), control: CGPoint(x: 12.4, y: 12.4))
        star.addQuadCurve(to: CGPoint(x: 2.0, y: 12.0), control: CGPoint(x: 11.6, y: 12.4))
        star.addQuadCurve(to: CGPoint(x: 12.0, y: 2.0), control: CGPoint(x: 11.6, y: 11.6))
        star.closeSubpath()
        ctx.addPath(star)
        ctx.fillPath()
    }

    private static func drawAiderPrompt(in ctx: CGContext, primary: CGColor, accent: CGColor) {
        ctx.setStrokeColor(primary)
        ctx.setLineWidth(2.4)
        ctx.move(to: CGPoint(x: 4.8, y: 7.2))
        ctx.addLine(to: CGPoint(x: 10.8, y: 12.0))
        ctx.addLine(to: CGPoint(x: 4.8, y: 16.8))
        ctx.strokePath()

        ctx.setStrokeColor(accent)
        ctx.move(to: CGPoint(x: 12.8, y: 16.8))
        ctx.addLine(to: CGPoint(x: 19.2, y: 16.8))
        ctx.strokePath()
    }

    private static func drawCursorCube(in ctx: CGContext, primary: CGColor, accent: CGColor) {
        let topRight = CGMutablePath()
        topRight.move(to: CGPoint(x: 12.0, y: 3.0))
        topRight.addLine(to: CGPoint(x: 19.8, y: 7.5))
        topRight.addLine(to: CGPoint(x: 12.0, y: 12.0))
        topRight.closeSubpath()
        ctx.addPath(topRight)
        ctx.setFillColor(accent)
        ctx.fillPath()

        ctx.setStrokeColor(primary)
        ctx.setLineWidth(1.85)
        let hex = CGMutablePath()
        hex.move(to: CGPoint(x: 12.0, y: 3.0))
        hex.addLine(to: CGPoint(x: 19.8, y: 7.5))
        hex.addLine(to: CGPoint(x: 19.8, y: 16.5))
        hex.addLine(to: CGPoint(x: 12.0, y: 21.0))
        hex.addLine(to: CGPoint(x: 4.2, y: 16.5))
        hex.addLine(to: CGPoint(x: 4.2, y: 7.5))
        hex.closeSubpath()
        ctx.addPath(hex)
        ctx.strokePath()

        ctx.move(to: CGPoint(x: 4.2, y: 7.5))
        ctx.addLine(to: CGPoint(x: 12.0, y: 12.0))
        ctx.move(to: CGPoint(x: 12.0, y: 12.0))
        ctx.addLine(to: CGPoint(x: 19.8, y: 7.5))
        ctx.move(to: CGPoint(x: 12.0, y: 12.0))
        ctx.addLine(to: CGPoint(x: 12.0, y: 21.0))
        ctx.strokePath()
    }

    private static func drawGenericTerminal(in ctx: CGContext, color: CGColor) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.9)
        let box = CGPath(roundedRect: CGRect(x: 3.0, y: 4.6, width: 18.0, height: 14.8), cornerWidth: 3.0, cornerHeight: 3.0, transform: nil)
        ctx.addPath(box)
        ctx.strokePath()

        ctx.move(to: CGPoint(x: 7.0, y: 9.5))
        ctx.addLine(to: CGPoint(x: 10.2, y: 12.0))
        ctx.addLine(to: CGPoint(x: 7.0, y: 14.5))
        ctx.move(to: CGPoint(x: 12.2, y: 14.5))
        ctx.addLine(to: CGPoint(x: 16.6, y: 14.5))
        ctx.strokePath()
    }
}

public struct ProviderLogoBadge: View {
    let provider: AgentProvider
    let palette: ThemePalette
    let size: CGFloat

    public init(provider: AgentProvider, palette: ThemePalette, size: CGFloat = 28) {
        self.provider = provider
        self.palette = palette
        self.size = size
    }

    public var body: some View {
        Image(nsImage: ProviderIcons.brandBadgeImage(for: provider, size: size))
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
