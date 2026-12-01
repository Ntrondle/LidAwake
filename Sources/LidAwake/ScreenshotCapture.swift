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
        let scale = CGFloat(Double(env["LIDAWAKE_SCREENSHOT_SCALE"] ?? "2") ?? 2.0)
        let menuBarPath = env["LIDAWAKE_SCREENSHOT_MENUBAR_OUT"]

        tryEnableHiDPIDisplayMode()

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        app.appearance = appearance

        let delegate = CaptureAppDelegate(
            outputPath: outputPath,
            menuBarPath: (menuBarPath?.isEmpty == false) ? menuBarPath : nil,
            isActiveState: state != "idle",
            showOptions: showOptions,
            isDark: isDark,
            scale: scale,
            appearance: appearance
        )
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
        return delegate.exitCode
    }

    /// Switches the main virtual display to a 2x HiDPI mode when available.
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
}

@MainActor
private final class CaptureAppDelegate: NSObject, NSApplicationDelegate {
    let outputPath: String
    let menuBarPath: String?
    let isActiveState: Bool
    let showOptions: Bool
    let isDark: Bool
    let scale: CGFloat
    let appearance: NSAppearance?

    var exitCode: Int32 = 1
    private var activeWindows: [NSWindow] = []

    init(
        outputPath: String,
        menuBarPath: String?,
        isActiveState: Bool,
        showOptions: Bool,
        isDark: Bool,
        scale: CGFloat,
        appearance: NSAppearance?
    ) {
        self.outputPath = outputPath
        self.menuBarPath = menuBarPath
        self.isActiveState = isActiveState
        self.showOptions = showOptions
        self.isDark = isDark
        self.scale = scale
        self.appearance = appearance
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)

        let screenScale = NSScreen.main?.backingScaleFactor ?? 1.0
        let manager: SleepManager
        if isActiveState {
            manager = SleepManager(
                previewSleepDisabled: true,
                previewRemainingSeconds: 75 * 60,
                previewExpiryClockText: "10:15",
                previewPasswordlessConfigured: true
            )
        } else {
            manager = SleepManager(
                previewSleepDisabled: false,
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

        let (popWindow, popHost) = makeActiveWindow(for: popoverView)
        activeWindows.append(popWindow)

        var barWindowAndHost: (NSWindow, NSView)?
        if menuBarPath != nil {
            let stripView = MenuBarStripPreview(
                symbolName: manager.menuBarSymbolName,
                title: manager.menuBarTitle,
                isDark: isDark
            )
            .environment(\.colorScheme, isDark ? .dark : .light)
            .environment(\.controlActiveState, .key)
            .environment(\.displayScale, scale)

            let pair = makeActiveWindow(for: stripView, origin: NSPoint(x: 80, y: 560))
            activeWindows.append(pair.0)
            barWindowAndHost = pair
        }

        NSApp.activate(ignoringOtherApps: true)
        popWindow.makeKeyAndOrderFront(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }

            self.refit(window: popWindow, host: popHost)
            NSApp.activate(ignoringOtherApps: true)
            popWindow.makeKeyAndOrderFront(nil)

            fputs(
                "LidAwake screenshot: screenScale=\(screenScale), targetScale=\(self.scale), " +
                "isActive=\(NSApp.isActive), isKey=\(popWindow.isKeyWindow), state=\(self.isActiveState ? "active" : "idle")\n",
                stderr
            )

            let popOK = self.capture(host: popHost, to: self.outputPath)
            var barOK = true
            if let menuBarPath = self.menuBarPath, let (barWin, barHost) = barWindowAndHost {
                self.refit(window: barWin, host: barHost)
                barOK = self.capture(host: barHost, to: menuBarPath)
            }

            self.exitCode = (popOK && barOK) ? 0 : 1
            for win in self.activeWindows {
                win.orderOut(nil)
            }
            NSApp.stop(nil)
            if let event = NSEvent.otherEvent(
                with: .applicationDefined,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 0,
                data1: 0,
                data2: 0
            ) {
                NSApp.postEvent(event, atStart: true)
            }
        }
    }

    private func makeActiveWindow<V: View>(
        for view: V,
        origin: NSPoint = NSPoint(x: 80, y: 80)
    ) -> (NSWindow, NSHostingView<V>) {
        let hostingView = NSHostingView(rootView: view)
        hostingView.appearance = appearance
        hostingView.wantsLayer = true

        let size = hostingView.fittingSize
        let resolvedSize = NSSize(width: max(1, size.width), height: max(1, size.height))
        hostingView.frame = NSRect(origin: .zero, size: resolvedSize)

        let window = ScreenshotWindow(
            contentRect: NSRect(origin: origin, size: resolvedSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = hostingView
        window.setContentSize(resolvedSize)
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (window, hostingView)
    }

    private func refit(window: NSWindow, host: NSView) {
        let finalSize = host.fittingSize
        if finalSize.width > 0, finalSize.height > 0, finalSize != host.bounds.size {
            host.frame = NSRect(origin: .zero, size: finalSize)
            window.setContentSize(finalSize)
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    /// Upgrade only SwiftUI/AppKit vector drawing layers to @2x Retina without clearing
    /// pre-baked CoreUI image/symbol layers (button SF Symbols, disclosure chevrons, checkboxes).
    private func upgradeDrawingLayers(_ layer: CALayer, scale: CGFloat) {
        let className = NSStringFromClass(type(of: layer))
        let isVectorDrawingLayer =
            className.contains("Drawing") ||
            className.contains("TextLayer") ||
            className.contains("DisplayList")

        if isVectorDrawingLayer {
            layer.contentsScale = scale
            layer.setNeedsDisplay()
        }

        if let sublayers = layer.sublayers {
            for sub in sublayers {
                upgradeDrawingLayers(sub, scale: scale)
            }
        }
    }

    private func displayDrawingLayers(_ layer: CALayer) {
        let className = NSStringFromClass(type(of: layer))
        if className.contains("Drawing") || className.contains("TextLayer") || className.contains("DisplayList") {
            layer.displayIfNeeded()
        }
        if let sublayers = layer.sublayers {
            for sub in sublayers {
                displayDrawingLayers(sub)
            }
        }
    }

    private func capture(host: NSView, to outputPath: String) -> Bool {
        let targetBounds = host.bounds
        let pixelsWide = max(1, Int(ceil(targetBounds.width * scale)))
        let pixelsHigh = max(1, Int(ceil(targetBounds.height * scale)))

        if let rootLayer = host.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            upgradeDrawingLayers(rootLayer, scale: scale)
            CATransaction.commit()
            CATransaction.flush()

            let drawBlock = {
                self.displayDrawingLayers(rootLayer)
            }
            if let appearance {
                appearance.performAsCurrentDrawingAppearance(drawBlock)
            } else {
                drawBlock()
            }
            CATransaction.flush()
        }

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }
        rep.size = targetBounds.size

        let draw = {
            host.cacheDisplay(in: targetBounds, to: rep)
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(draw)
        } else {
            draw()
        }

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

/// Borderless window that can become key so AppKit renders active blue checkboxes and controls.
private final class ScreenshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Authentic macOS menu bar strip rendered with native SF Symbols for README screenshots.
private struct MenuBarStripPreview: View {
    let symbolName: String
    let title: String?
    let isDark: Bool

    var body: some View {
        HStack(spacing: 12) {
            Spacer()

            // Highlighted LidAwake menu bar item (active popover selection pill)
            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 13.5, weight: .medium))
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(isDark ? Color.white : Color.black.opacity(0.90))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.11))
            )

            Image(systemName: "wifi")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.84) : Color.black.opacity(0.80))

            Image(systemName: "battery.100percent")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.84) : Color.black.opacity(0.80))

            Image(systemName: "switch.2")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.84) : Color.black.opacity(0.80))

            Text("Tue 09:41")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.84))
        }
        .padding(.horizontal, 12)
        .frame(width: 320, height: 28)
        .background(
            isDark
                ? Color(red: 0.16, green: 0.17, blue: 0.19)
                : Color(red: 0.935, green: 0.94, blue: 0.95)
        )
    }
}
