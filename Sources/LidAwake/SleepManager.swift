import AppKit
import Foundation
import LidAwakeCore
import Observation
import ServiceManagement
import UserNotifications

struct CommandResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String

    var succeeded: Bool { exitCode == 0 }
}

enum ShellRunner {
    static func run(
        executable: String,
        arguments: [String]
    ) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = runSync(executable: executable, arguments: arguments)
                continuation.resume(returning: result)
            }
        }
    }

    static func runSync(
        executable: String,
        arguments: [String]
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            return CommandResult(
                exitCode: process.terminationStatus,
                stdout: String(decoding: stdoutData, as: UTF8.self),
                stderr: String(decoding: stderrData, as: UTF8.self)
            )
        } catch {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: error.localizedDescription
            )
        }
    }

    /// Runs a shell command with native macOS administrator authorization (Touch ID / password).
    /// Passes the shell command via `argv` so no AppleScript string escaping is needed.
    static func runWithAdminPrivileges(_ shellCommand: String) async -> CommandResult {
        let script = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges
        end run
        """
        return await run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script, "--", shellCommand]
        )
    }

    static func isUserCancelled(_ result: CommandResult) -> Bool {
        result.stderr.localizedCaseInsensitiveContains("user canceled") ||
        result.stderr.contains("-128")
    }
}

@MainActor
@Observable
final class SleepManager {
    private enum DefaultsKey {
        static let expiresAt = "LidAwake.expiresAt"
        static let reEnableOnQuit = "LidAwake.reEnableOnQuit"
        static let notificationsEnabled = "LidAwake.notificationsEnabled"
    }

    // MARK: - Published State

    private(set) var isSleepDisabled: Bool = false
    private(set) var expiresAt: Date?
    private(set) var remainingSeconds: TimeInterval = 0
    private(set) var isBusy: Bool = false
    private(set) var isPasswordlessConfigured: Bool = false
    private(set) var errorMessage: String?
    private(set) var statusMessage: String?

    var reEnableOnQuit: Bool {
        didSet {
            UserDefaults.standard.set(reEnableOnQuit, forKey: DefaultsKey.reEnableOnQuit)
        }
    }

    var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: DefaultsKey.notificationsEnabled)
            if notificationsEnabled {
                requestNotificationPermissionIfAvailable()
            }
        }
    }

    private(set) var launchAtLogin: Bool = false

    var onStatusAppearanceChanged: (() -> Void)?

    // MARK: - Private Timers & Flags

    private var tickTimer: Timer?
    private var syncTimer: Timer?
    private var currentSyncInterval: TimeInterval = 0
    private var wakeObserver: NSObjectProtocol?
    private var timerActivity: NSObjectProtocol?
    private var sentFiveMinuteWarning: Bool = false
    private var isExpiring: Bool = false
    private var expiryFailedForTarget: Date?
    private var previewExpiryClockText: String?

    // MARK: - Computed Helpers

    var hasActiveTimer: Bool {
        isSleepDisabled && expiresAt != nil
    }

    var isExternalOverride: Bool {
        isSleepDisabled && expiresAt == nil
    }

    var formattedCountdown: String {
        PmsetLogic.formatCountdown(remainingSeconds)
    }

    var formattedExpiryClockTime: String? {
        if let previewExpiryClockText {
            return previewExpiryClockText
        }
        guard let expiresAt else { return nil }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = Calendar.current.isDateInToday(expiresAt) ? .none : .short
        return formatter.string(from: expiresAt)
    }

    var menuBarSymbolName: String {
        if isSleepDisabled {
            return hasActiveTimer ? "sun.max.fill" : "exclamationmark.triangle.fill"
        }
        return "moon.zzz"
    }

    var menuBarTitle: String? {
        guard isSleepDisabled else { return nil }
        if hasActiveTimer {
            return formattedCountdown
        }
        return "No Timer"
    }

    // MARK: - Lifecycle

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.reEnableOnQuit) == nil {
            defaults.set(true, forKey: DefaultsKey.reEnableOnQuit)
        }
        if defaults.object(forKey: DefaultsKey.notificationsEnabled) == nil {
            defaults.set(true, forKey: DefaultsKey.notificationsEnabled)
        }
        self.reEnableOnQuit = defaults.bool(forKey: DefaultsKey.reEnableOnQuit)
        self.notificationsEnabled = defaults.bool(forKey: DefaultsKey.notificationsEnabled)
        self.isPasswordlessConfigured = FileManager.default.fileExists(atPath: PmsetLogic.sudoersPath)
        self.launchAtLogin = Self.currentLaunchAtLoginStatus()

        updateTimerSchedules()
        observeSystemWake()

        if notificationsEnabled {
            requestNotificationPermissionIfAvailable()
        }

        Task {
            await refreshFromSystem(reconcileSavedTimer: true)
        }
    }

    /// Deterministic in-memory initializer used for headless README screenshot rendering.
    init(
        previewSleepDisabled: Bool,
        previewRemainingSeconds: TimeInterval = 0,
        previewExpiryClockText: String? = nil,
        previewPasswordlessConfigured: Bool = true
    ) {
        self.reEnableOnQuit = true
        self.notificationsEnabled = true
        self.launchAtLogin = true
        self.isPasswordlessConfigured = previewPasswordlessConfigured
        self.isSleepDisabled = previewSleepDisabled
        self.remainingSeconds = previewRemainingSeconds
        self.previewExpiryClockText = previewExpiryClockText
        if previewSleepDisabled && previewRemainingSeconds > 0 {
            self.expiresAt = Date().addingTimeInterval(previewRemainingSeconds)
        } else {
            self.expiresAt = nil
        }
    }

    func shutdown() {
        tickTimer?.invalidate()
        tickTimer = nil
        syncTimer?.invalidate()
        syncTimer = nil
        currentSyncInterval = 0
        endTimerActivity()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        restoreSleepSynchronouslyIfNeeded()
    }

    // MARK: - Public Actions

    func disableSleep(for duration: TimeInterval) async {
        guard duration >= 60 else {
            errorMessage = "Please choose a timer of at least 1 minute."
            return
        }
        clearMessages()
        isBusy = true
        defer { isBusy = false }

        let succeeded = await applyPmset(disableSleep: true)
        guard succeeded else { return }

        let targetDate = Date().addingTimeInterval(duration)
        isSleepDisabled = true
        setActiveTimer(expiresAt: targetDate)
        sentFiveMinuteWarning = duration <= 5 * 60
        statusMessage = "Lid-closed sleep disabled until \(formattedExpiryClockTime ?? "")."
        updateTimerSchedules()
        notifyAppearanceChanged()
    }

    func extendTimer(by additionalSeconds: TimeInterval) {
        guard isSleepDisabled else { return }
        clearMessages()
        let base = max(expiresAt ?? Date(), Date())
        let newTarget = base.addingTimeInterval(additionalSeconds)
        setActiveTimer(expiresAt: newTarget)
        if remainingSeconds > 5 * 60 {
            sentFiveMinuteWarning = false
        }
        statusMessage = "Timer extended until \(formattedExpiryClockTime ?? "")."
        notifyAppearanceChanged()
    }

    func attachTimerToExternalOverride(for duration: TimeInterval) {
        guard isSleepDisabled else { return }
        clearMessages()
        let targetDate = Date().addingTimeInterval(duration)
        setActiveTimer(expiresAt: targetDate)
        sentFiveMinuteWarning = duration <= 5 * 60
        statusMessage = "Timer attached — sleep will re-enable at \(formattedExpiryClockTime ?? "")."
        updateTimerSchedules()
        notifyAppearanceChanged()
    }

    func reEnableNormalSleep(reason: String? = nil) async {
        clearMessages()
        isBusy = true
        defer { isBusy = false }

        let succeeded = await applyPmset(disableSleep: false)
        guard succeeded else { return }

        clearActiveTimer()
        isSleepDisabled = false
        if let reason {
            statusMessage = reason
        } else {
            statusMessage = "Normal lid-closed sleep re-enabled."
        }
        updateTimerSchedules()
        notifyAppearanceChanged()
    }

    func installPasswordlessHelper() async {
        clearMessages()
        let username = NSUserName()
        guard let command = PmsetLogic.installSudoersShellCommand(for: username) else {
            errorMessage = "Unable to build sudoers rule for user '\(username)'."
            return
        }

        isBusy = true
        defer { isBusy = false }

        let result = await ShellRunner.runWithAdminPrivileges(command)
        if result.succeeded {
            isPasswordlessConfigured = FileManager.default.fileExists(atPath: PmsetLogic.sudoersPath)
            statusMessage = "Automatic passwordless toggle installed."
        } else if !ShellRunner.isUserCancelled(result) {
            errorMessage = "Failed to install helper: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    func removePasswordlessHelper() async {
        clearMessages()
        isBusy = true
        defer { isBusy = false }

        let result = await ShellRunner.runWithAdminPrivileges("/bin/rm -f \(PmsetLogic.sudoersPath)")
        if result.succeeded {
            isPasswordlessConfigured = FileManager.default.fileExists(atPath: PmsetLogic.sudoersPath)
            statusMessage = "Passwordless sudoers rule removed."
        } else if !ShellRunner.isUserCancelled(result) {
            errorMessage = "Failed to remove rule: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleIdentifier != nil else {
            errorMessage = "Launch at Login is only available when running as LidAwake.app."
            launchAtLogin = false
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.currentLaunchAtLoginStatus()
        } catch {
            launchAtLogin = Self.currentLaunchAtLoginStatus()
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    private static func currentLaunchAtLoginStatus() -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    func refreshFromSystem(reconcileSavedTimer: Bool = false) async {
        guard !isBusy, !isExpiring else { return }
        isPasswordlessConfigured = FileManager.default.fileExists(atPath: PmsetLogic.sudoersPath)

        let result = await ShellRunner.run(executable: PmsetLogic.pmsetPath, arguments: ["-g"])
        guard !isBusy, !isExpiring else { return }
        guard result.succeeded, let observedDisabled = PmsetLogic.parseSleepDisabled(from: result.stdout) else {
            return
        }

        let now = Date()
        let savedDate = reconcileSavedTimer ? loadSavedExpiresAt() : expiresAt
        let action = PmsetLogic.reconcile(
            systemSleepDisabled: observedDisabled,
            savedExpiresAt: savedDate,
            now: now
        )

        isSleepDisabled = observedDisabled

        switch action {
        case .clearTimer:
            clearActiveTimer()
        case .resumeTimer(let target):
            setActiveTimer(expiresAt: target)
        case .restoreSleepNow:
            if expiryFailedForTarget != savedDate {
                await handleTimerExpiry()
            }
        case .markExternalOverride:
            clearActiveTimer()
        }

        updateTimerSchedules()
        notifyAppearanceChanged()
    }

    // MARK: - Private Implementation

    private func applyPmset(disableSleep: Bool) async -> Bool {
        let value = disableSleep ? "1" : "0"

        // 1. Fast, passwordless path (works even with lid closed / screen locked)
        let sudoResult = await ShellRunner.run(
            executable: "/usr/bin/sudo",
            arguments: ["-n", PmsetLogic.pmsetPath, "-a", "disablesleep", value]
        )
        if sudoResult.succeeded {
            isPasswordlessConfigured = true
            return true
        }

        // Refresh helper state in case sudoers rule was removed or never installed
        isPasswordlessConfigured = FileManager.default.fileExists(atPath: PmsetLogic.sudoersPath)

        // 2. Fallback to native macOS administrator authorization prompt
        let adminResult = await ShellRunner.runWithAdminPrivileges("\(PmsetLogic.pmsetPath) -a disablesleep \(value)")
        if adminResult.succeeded {
            return true
        }

        if !ShellRunner.isUserCancelled(adminResult) {
            let detail = adminResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            errorMessage = detail.isEmpty ? "pmset command failed (exit \(adminResult.exitCode))." : detail
        }
        return false
    }

    private func updateTimerSchedules() {
        // Only run the 1s countdown timer while a timer is actually active.
        // Hold an App Nap–exempt activity token so macOS does not throttle or suspend the timer
        // while the lid is closed and no windows are visible.
        if hasActiveTimer {
            beginTimerActivityIfNeeded()
            if tickTimer == nil {
                let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleTick()
                    }
                }
                timer.tolerance = 0.15
                RunLoop.main.add(timer, forMode: .common)
                tickTimer = timer
            }
        } else {
            if let existingTick = tickTimer {
                existingTick.invalidate()
                tickTimer = nil
            }
            endTimerActivity()
        }

        // Poll pmset -g every 30s when idle (normal sleep), or every 5s while sleep is disabled
        let desiredSyncInterval: TimeInterval = isSleepDisabled ? 5.0 : 30.0
        if currentSyncInterval != desiredSyncInterval || syncTimer == nil {
            syncTimer?.invalidate()
            let timer = Timer(timeInterval: desiredSyncInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refreshFromSystem(reconcileSavedTimer: false)
                }
            }
            timer.tolerance = isSleepDisabled ? 1.0 : 5.0
            RunLoop.main.add(timer, forMode: .common)
            syncTimer = timer
            currentSyncInterval = desiredSyncInterval
        }
    }

    private func beginTimerActivityIfNeeded() {
        guard timerActivity == nil else { return }
        timerActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
            reason: "LidAwake countdown timer active"
        )
    }

    private func endTimerActivity() {
        if let token = timerActivity {
            ProcessInfo.processInfo.endActivity(token)
            timerActivity = nil
        }
    }

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshFromSystem(reconcileSavedTimer: false)
            }
        }
    }

    private func handleTick() {
        guard isSleepDisabled, let expiresAt else {
            if remainingSeconds != 0 {
                remainingSeconds = 0
                notifyAppearanceChanged()
            }
            return
        }

        let remaining = expiresAt.timeIntervalSinceNow
        if remaining <= 0 {
            remainingSeconds = 0
            notifyAppearanceChanged()
            if expiryFailedForTarget != expiresAt {
                Task {
                    await handleTimerExpiry()
                }
            }
            return
        }

        let previousDisplay = PmsetLogic.formatCountdown(remainingSeconds)
        remainingSeconds = remaining

        if !sentFiveMinuteWarning && remaining <= 5 * 60 && remaining > 4 * 60 {
            sentFiveMinuteWarning = true
            sendNotification(
                title: "LidAwake: 5 minutes remaining",
                body: "Normal lid-closed sleep will re-enable automatically at \(formattedExpiryClockTime ?? "soon")."
            )
        }

        if PmsetLogic.formatCountdown(remaining) != previousDisplay {
            notifyAppearanceChanged()
        }
    }

    private func handleTimerExpiry() async {
        guard !isExpiring else { return }
        isExpiring = true
        defer { isExpiring = false }

        let targetAtExpiry = expiresAt
        let succeeded = await applyPmset(disableSleep: false)
        if succeeded {
            clearActiveTimer()
            isSleepDisabled = false
            let shouldSleep = SystemPower.shouldSleepNowOnExpiry()
            statusMessage = shouldSleep
                ? "Timer finished — normal sleep re-enabled and putting Mac to sleep."
                : "Timer finished — normal sleep re-enabled."
            sendNotification(
                title: "Normal Sleep Re-enabled",
                body: shouldSleep
                    ? "LidAwake timer finished and put your Mac to sleep with the lid closed."
                    : "LidAwake timer finished and ran pmset -a disablesleep 0."
            )
            updateTimerSchedules()
            notifyAppearanceChanged()

            if shouldSleep {
                await SystemPower.waitUntilSleepEnabled()
                // Brief pause so cleared timer state and notification flush before sleep; re-check lid state.
                try? await Task.sleep(nanoseconds: 250_000_000)
                if SystemPower.shouldSleepNowOnExpiry() {
                    let slept = await SystemPower.sleepSystemNow()
                    if !slept {
                        errorMessage = "Normal sleep re-enabled, but automatic sleep request failed."
                    }
                }
            }
            return
        } else {
            expiryFailedForTarget = targetAtExpiry
            errorMessage = "Timer expired, but admin authorization is required to re-enable sleep."
            sendNotification(
                title: "LidAwake Timer Expired",
                body: "Action needed: click LidAwake to re-enable normal sleep (or install passwordless helper)."
            )
        }
        updateTimerSchedules()
        notifyAppearanceChanged()
    }

    private func restoreSleepSynchronouslyIfNeeded() {
        guard reEnableOnQuit, isSleepDisabled else { return }
        let result = ShellRunner.runSync(
            executable: "/usr/bin/sudo",
            arguments: ["-n", PmsetLogic.pmsetPath, "-a", "disablesleep", "0"]
        )
        if result.succeeded {
            clearActiveTimer()
        }
    }

    private func setActiveTimer(expiresAt date: Date) {
        self.expiresAt = date
        self.remainingSeconds = max(0, date.timeIntervalSinceNow)
        self.expiryFailedForTarget = nil
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: DefaultsKey.expiresAt)
    }

    private func clearActiveTimer() {
        self.expiresAt = nil
        self.remainingSeconds = 0
        self.sentFiveMinuteWarning = false
        self.expiryFailedForTarget = nil
        UserDefaults.standard.removeObject(forKey: DefaultsKey.expiresAt)
    }

    private func loadSavedExpiresAt() -> Date? {
        let timestamp = UserDefaults.standard.double(forKey: DefaultsKey.expiresAt)
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    private func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }

    private func notifyAppearanceChanged() {
        onStatusAppearanceChanged?()
    }

    // MARK: - Notifications

    private func requestNotificationPermissionIfAvailable() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        Task.detached {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    private func sendNotification(title: String, body: String) {
        guard notificationsEnabled, Bundle.main.bundleIdentifier != nil else { return }
        Task.detached {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}
