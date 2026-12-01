import AppKit
import LidAwakeCore
import SwiftUI

@main
struct LidAwakeMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        if let screenshotDir = screenshotOutputDirectory() {
            let ok = ScreenshotRenderer.renderAll(to: URL(fileURLWithPath: screenshotDir))
            exit(ok ? 0 : 1)
        }

        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private static func screenshotOutputDirectory() -> String? {
        if let envDir = ProcessInfo.processInfo.environment["LIDAWAKE_SCREENSHOT_DIR"], !envDir.isEmpty {
            return envDir
        }
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--screenshot"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return nil
    }
}

@MainActor
enum ScreenshotRenderer {
    static func renderAll(to dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let appearance = NSAppearance(named: .aqua)
            NSApp.appearance = appearance

            let idleManager = SleepManager(
                previewSleepDisabled: false,
                previewPasswordlessConfigured: true
            )
            let activeManager = SleepManager(
                previewSleepDisabled: true,
                previewRemainingSeconds: 75 * 60,
                previewExpiryClockText: "10:15",
                previewPasswordlessConfigured: true
            )

            try renderPopover(manager: idleManager, to: dir.appendingPathComponent("idle.png"))
            try renderPopover(manager: activeManager, to: dir.appendingPathComponent("active.png"))
            try renderMenuBarSymbol("moon.zzz", to: dir.appendingPathComponent("symbol_idle.png"))
            try renderMenuBarSymbol("sun.max.fill", to: dir.appendingPathComponent("symbol_active.png"))
            return true
        } catch {
            fputs("Screenshot rendering failed: \(error)\n", stderr)
            return false
        }
    }

    private static func renderPopover(manager: SleepManager, to url: URL) throws {
        let bgColor = NSColor(calibratedRed: 0.945, green: 0.945, blue: 0.952, alpha: 1.0)
        let rootView = MenuBarView(manager: manager, onQuit: {})
            .background(Color(nsColor: bgColor))
            .environment(\.colorScheme, .light)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.appearance = NSAppearance(named: .aqua)

        let initialSize = hostingView.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.isOpaque = true
        window.backgroundColor = bgColor
        window.contentView = hostingView
        window.orderFront(nil)

        hostingView.frame = NSRect(origin: .zero, size: initialSize)
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        let finalSize = hostingView.fittingSize
        window.setContentSize(finalSize)
        hostingView.frame = NSRect(origin: .zero, size: finalSize)
        hostingView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let scale = 2
        let pixelWidth = max(1, Int(ceil(finalSize.width)) * scale)
        let pixelHeight = max(1, Int(ceil(finalSize.height)) * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "LidAwake.Screenshot", code: 1)
        }
        rep.size = finalSize
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        window.orderOut(nil)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "LidAwake.Screenshot", code: 2)
        }
        try png.write(to: url)
    }

    private static func renderMenuBarSymbol(_ symbolName: String, to url: URL) throws {
        let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .medium)
            .applying(.init(hierarchicalColor: .black))
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else {
            throw NSError(domain: "LidAwake.Screenshot", code: 3)
        }

        let size = NSSize(width: 48, height: 48)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "LidAwake.Screenshot", code: 4)
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let imgSize = symbol.size
        let drawRect = NSRect(
            x: (size.width - imgSize.width) / 2,
            y: (size.height - imgSize.height) / 2,
            width: imgSize.width,
            height: imgSize.height
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "LidAwake.Screenshot", code: 5)
        }
        try png.write(to: url)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var sleepManager: SleepManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        sleepManager = SleepManager()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }

        let contentView = MenuBarView(manager: sleepManager) {
            NSApp.terminate(nil)
        }
        let hostingController = NSHostingController(rootView: contentView)
        hostingController.sizingOptions = [.preferredContentSize]

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = hostingController

        sleepManager.onStatusAppearanceChanged = { [weak self] in
            self?.updateStatusItemAppearance()
        }
        updateStatusItemAppearance()
    }

    func applicationWillTerminate(_ notification: Notification) {
        sleepManager?.shutdown()
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        if event.type == .rightMouseUp {
            showQuickContextMenu(from: sender)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            Task {
                await sleepManager.refreshFromSystem(reconcileSavedTimer: false)
            }
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate()
        }
    }

    private func showQuickContextMenu(from button: NSStatusBarButton) {
        popover.performClose(nil)
        let menu = NSMenu()

        if sleepManager.isSleepDisabled {
            let statusTitle = sleepManager.hasActiveTimer
                ? "Sleep Disabled (\(sleepManager.formattedCountdown) left)"
                : "Sleep Disabled (No Timer)"
            let header = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            let reEnableItem = NSMenuItem(
                title: "Re-enable Normal Sleep Now",
                action: #selector(contextReEnableSleep),
                keyEquivalent: ""
            )
            reEnableItem.target = self
            menu.addItem(reEnableItem)
        } else {
            let header = NSMenuItem(title: "Normal Sleep Active", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for preset in [TimerPreset(title: "Disable for 30m", seconds: 30 * 60),
                           TimerPreset(title: "Disable for 1h", seconds: 60 * 60),
                           TimerPreset(title: "Disable for 2h", seconds: 2 * 60 * 60)] {
                let item = NSMenuItem(
                    title: preset.title,
                    action: #selector(contextStartPreset(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = preset.seconds
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit LidAwake", action: #selector(contextQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func contextReEnableSleep() {
        Task { await sleepManager.reEnableNormalSleep() }
    }

    @objc private func contextStartPreset(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        Task { await sleepManager.disableSleep(for: seconds) }
    }

    @objc private func contextQuit() {
        NSApp.terminate(nil)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }

        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let image = NSImage(
            systemSymbolName: sleepManager.menuBarSymbolName,
            accessibilityDescription: "LidAwake"
        )?.withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image

        if let title = sleepManager.menuBarTitle {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            button.attributedTitle = NSAttributedString(
                string: " \(title)",
                attributes: [.font: font]
            )
            button.toolTip = sleepManager.hasActiveTimer
                ? "LidAwake: Lid-closed sleep disabled (\(title) remaining)"
                : "LidAwake: Lid-closed sleep disabled (no timer set)"
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = "LidAwake: Normal sleep active"
        }
    }
}
