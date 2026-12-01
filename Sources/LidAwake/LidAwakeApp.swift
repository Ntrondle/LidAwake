import AppKit
import LidAwakeCore
import SwiftUI

@main
struct LidAwakeMain {
    @MainActor
    static func main() {
        if let outputPath = ProcessInfo.processInfo.environment["LIDAWAKE_SCREENSHOT"], !outputPath.isEmpty {
            exit(ScreenshotCapture.run(outputPath: outputPath))
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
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
