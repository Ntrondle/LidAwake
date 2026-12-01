import AppKit
import CoreGraphics
import Foundation
import LidAwakeCore
import QuartzCore
import SwiftUI

@MainActor
enum ScreenshotCapture {
    static func run(outputPath: String) -> Int32 {
        let env = ProcessInfo.processInfo.environment
        let state = (env["LIDAWAKE_SCREENSHOT_STATE"] ?? "active").lowercased()
        let showOptions = ["1", "true", "yes"].contains((env["LIDAWAKE_SCREENSHOT_OPTIONS"] ?? "0").lowercased())
        let isDark = (env["LIDAWAKE_SCREENSHOT_APPEARANCE"] ?? "light").lowercased() == "dark"
        let scale = CGFloat(Double(env["LIDAWAKE_SCREENSHOT_SCALE"] ?? "3") ?? 3.0)

        tryEnableHiDPIDisplayMode()

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        app.appearance = appearance

        let screenScale = NSScreen.main?.backingScaleFactor ?? 1.0
        fputs("LidAwake screenshot: screenScale=\(screenScale), targetScale=\(scale), state=\(state)\n", stderr)

        let manager: SleepManager
        if state == "idle" {
            manager = SleepManager(
                previewSleepDisabled: false,
                previewPasswordlessConfigured: true
            )
        } else {
            manager = SleepManager(
                previewSleepDisabled: true,
                previewRemainingSeconds: 75 * 60,
                previewExpiryClockText: "10:15",
                previewPasswordlessConfigured: true
            )
        }

        let popoverBg = isDark
            ? Color(red: 0.155, green: 0.155, blue: 0.165)
            : Color(red: 0.965, green: 0.965, blue: 0.973)

        let popoverView = MenuBarView(manager: manager, initialShowOptions: showOptions) {}
            .background(popoverBg)
            .environment(\.colorScheme, isDark ? .dark : .light)
            .environment(\.controlActiveState, .key)
            .environment(\.displayScale, scale)

        guard renderViewToPNG(popoverView, appearance: appearance, scale: scale, to: outputPath) else {
            fputs("LidAwake: failed to render popover screenshot to \(outputPath)\n", stderr)
            return 1
        }

        if let menuBarPath = env["LIDAWAKE_SCREENSHOT_MENUBAR_OUT"], !menuBarPath.isEmpty {
            let stripView = MenuBarStripPreview(
                symbolName: manager.menuBarSymbolName,
                title: manager.menuBarTitle,
                isDark: isDark
            )
            .environment(\.colorScheme, isDark ? .dark : .light)
            .environment(\.controlActiveState, .key)
            .environment(\.displayScale, scale)

            guard renderViewToPNG(stripView, appearance: appearance, scale: scale, to: menuBarPath) else {
                fputs("LidAwake: failed to render menu bar strip to \(menuBarPath)\n", stderr)
                return 1
            }
        }

        return 0
    }

    /// Switches the main virtual display to a 2x HiDPI mode when available (e.g. on macOS CI runners).
    private static func tryEnableHiDPIDisplayMode() {
        let displayID = CGMainDisplayID()
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return
        }
        if let current = CGDisplayCopyDisplayMode(displayID), current.pixelWidth >= current.width * 2 {
            return
        }
        let hidpiModes = modes.filter { $0.pixelWidth >= $0.width * 2 && $0.width >= 1024 }
        if let best = hidpiModes.sorted(by: { $0.width > $1.width }).first {
            let err = CGDisplaySetDisplayMode(displayID, best, nil)
            fputs("LidAwake screenshot: switched display to HiDPI \(best.width)x\(best.height) (\(best.pixelWidth)x\(best.pixelHeight) px), err=\(err.rawValue)\n", stderr)
        }
    }

    private static func applyContentsScale(_ layer: CALayer, scale: CGFloat) {
        layer.contentsScale = scale
        layer.setNeedsDisplay()
        if let sublayers = layer.sublayers {
            for sub in sublayers {
                applyContentsScale(sub, scale: scale)
            }
        }
    }

    private static func displayLayersRecursively(_ layer: CALayer) {
        layer.displayIfNeeded()
        if let sublayers = layer.sublayers {
            for sub in sublayers {
                displayLayersRecursively(sub)
            }
        }
    }

    private static func renderViewToPNG<V: View>(
        _ view: V,
        appearance: NSAppearance?,
        scale: CGFloat,
        to outputPath: String
    ) -> Bool {
        let hostingView = NSHostingView(rootView: view)
        hostingView.appearance = appearance
        hostingView.wantsLayer = true

        let size = hostingView.fittingSize
        guard size.width > 0, size.height > 0 else { return false }

        let bounds = NSRect(origin: .zero, size: size)
        hostingView.frame = bounds

        let window = ScreenshotWindow(
            contentRect: NSRect(x: 80, y: 80, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = hostingView
        window.setContentSize(size)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        hostingView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))

        let finalSize = hostingView.fittingSize
        if finalSize.width > 0, finalSize.height > 0, finalSize != size {
            hostingView.frame = NSRect(origin: .zero, size: finalSize)
            window.setContentSize(finalSize)
            hostingView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        }

        let targetBounds = hostingView.bounds
        let pixelsWide = max(1, Int(ceil(targetBounds.width * scale)))
        let pixelsHigh = max(1, Int(ceil(targetBounds.height * scale)))

        if let rootLayer = hostingView.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyContentsScale(rootLayer, scale: scale)
            CATransaction.commit()
            CATransaction.flush()

            let drawBlock = {
                displayLayersRecursively(rootLayer)
            }
            if let appearance {
                appearance.performAsCurrentDrawingAppearance(drawBlock)
            } else {
                drawBlock()
            }
            CATransaction.flush()
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgContext = CGContext(
                  data: nil,
                  width: pixelsWide,
                  height: pixelsHigh,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            window.orderOut(nil)
            return false
        }

        cgContext.interpolationQuality = .high
        cgContext.setAllowsAntialiasing(true)
        cgContext.setShouldAntialias(true)
        cgContext.setAllowsFontSmoothing(true)
        cgContext.setShouldSmoothFonts(true)

        let renderBlock = {
            if let rootLayer = hostingView.layer {
                cgContext.saveGState()
                if rootLayer.isGeometryFlipped {
                    cgContext.translateBy(x: 0, y: CGFloat(pixelsHigh))
                    cgContext.scaleBy(x: scale, y: -scale)
                } else {
                    cgContext.scaleBy(x: scale, y: scale)
                }
                rootLayer.render(in: cgContext)
                cgContext.restoreGState()
            }
        }

        if let appearance {
            appearance.performAsCurrentDrawingAppearance(renderBlock)
        } else {
            renderBlock()
        }

        window.orderOut(nil)

        guard let cgImage = cgContext.makeImage() else {
            return false
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = targetBounds.size
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }

        let url = URL(fileURLWithPath: outputPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try pngData.write(to: url, options: .atomic)
            return true
        } catch {
            fputs("LidAwake: failed to write \(outputPath): \(error)\n", stderr)
            return false
        }
    }
}

/// Borderless window that can become key so AppKit renders buttons and checkboxes in active tint colors.
private final class ScreenshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Authentic macOS menu bar items rendered with native SF Symbols on a transparent background
/// so `scripts/screenshot.py` can composite them onto a floating menu bar pill.
private struct MenuBarStripPreview: View {
    let symbolName: String
    let title: String?
    let isDark: Bool

    var body: some View {
        HStack(spacing: 13) {
            Spacer()

            // Highlighted LidAwake menu bar item (active popover selection pill)
            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 13.5, weight: .medium))
                if let title {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(isDark ? Color.white : Color.black.opacity(0.90))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.11))
            )

            Image(systemName: "wifi")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.82))

            Image(systemName: "battery.100percent")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.82))

            Text("Tue 09:41")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.90) : Color.black.opacity(0.86))
        }
        .padding(.horizontal, 14)
        .frame(width: 320, height: 28)
        .background(Color.clear)
    }
}
