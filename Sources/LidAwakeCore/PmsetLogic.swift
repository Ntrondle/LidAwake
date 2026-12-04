import Foundation

public struct TimerPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let seconds: TimeInterval

    public init(title: String, seconds: TimeInterval) {
        self.id = title
        self.title = title
        self.seconds = seconds
    }

    public static let defaults: [TimerPreset] = [
        TimerPreset(title: "15m", seconds: 15 * 60),
        TimerPreset(title: "30m", seconds: 30 * 60),
        TimerPreset(title: "1h", seconds: 60 * 60),
        TimerPreset(title: "2h", seconds: 2 * 60 * 60),
        TimerPreset(title: "4h", seconds: 4 * 60 * 60)
    ]

    public static let extensions: [TimerPreset] = [
        TimerPreset(title: "+15m", seconds: 15 * 60),
        TimerPreset(title: "+30m", seconds: 30 * 60),
        TimerPreset(title: "+1h", seconds: 60 * 60)
    ]
}

public enum ReconcileAction: Equatable, Sendable {
    case clearTimer
    case resumeTimer(expiresAt: Date)
    case restoreSleepNow
    case markExternalOverride
}

public enum PmsetLogic {
    public static let sudoersPath = "/etc/sudoers.d/lidawake"
    public static let pmsetPath = "/usr/bin/pmset"

    /// Parses the `SleepDisabled` value from `pmset -g` output.
    /// Returns `true` when `SleepDisabled` is `1`, `false` when `0`, or `nil` if absent.
    public static func parseSleepDisabled(from output: String) -> Bool? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("sleepdisabled") else { continue }
            let parts = trimmed.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, parts[0].lowercased() == "sleepdisabled" else { continue }
            if parts[1] == "1" {
                return true
            } else if parts[1] == "0" {
                return false
            }
        }
        return nil
    }

    /// Validates a POSIX username so it is safe to embed in a sudoers file.
    public static func isValidUsername(_ username: String) -> Bool {
        guard !username.isEmpty, username.count <= 64, !username.hasPrefix("-") else {
            return false
        }
        return username.unicodeScalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z") ||
            (scalar >= "A" && scalar <= "Z") ||
            (scalar >= "0" && scalar <= "9") ||
            scalar == "_" || scalar == "." || scalar == "-"
        }
    }

    /// Generates the minimal, tightly scoped sudoers rule allowing only toggling `pmset -a disablesleep 1/0`
    /// and requesting immediate sleep (`pmset sleepnow`) when a timer expires with the lid closed.
    public static func sudoersRule(for username: String) -> String? {
        guard isValidUsername(username) else { return nil }
        return """
        # Managed by LidAwake - allows toggling lid-closed sleep without a password prompt
        \(username) ALL=(root) NOPASSWD: \(pmsetPath) -a disablesleep 1, \(pmsetPath) -a disablesleep 0, \(pmsetPath) sleepnow
        """
    }

    /// Builds the root shell command that atomically validates and installs the sudoers file.
    public static func installSudoersShellCommand(for username: String) -> String? {
        guard let rule = sudoersRule(for: username) else { return nil }
        return """
        tmp=$(/usr/bin/mktemp /tmp/lidawake.sudoers.XXXXXX) || exit 1
        /bin/cat <<'LIDAWAKE_EOF' > "$tmp"
        \(rule)
        LIDAWAKE_EOF
        if /usr/sbin/chown root:wheel "$tmp" && /bin/chmod 0440 "$tmp" && /usr/sbin/visudo -cf "$tmp"; then
            /bin/mv "$tmp" \(sudoersPath)
        else
            /bin/rm -f "$tmp"
            exit 1
        fi
        """
    }

    /// Formats a remaining duration as `HH:mm` (rounded up to whole minutes while > 0).
    public static func formatCountdown(_ interval: TimeInterval) -> String {
        let totalMinutes = max(0, Int(ceil(interval / 60.0)))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return String(format: "%02d:%02d", hours, minutes)
    }

    /// Reconciles observed system `SleepDisabled` state with any persisted expiration timestamp.
    public static func reconcile(
        systemSleepDisabled: Bool,
        savedExpiresAt: Date?,
        now: Date
    ) -> ReconcileAction {
        guard systemSleepDisabled else {
            return .clearTimer
        }
        guard let expiresAt = savedExpiresAt else {
            return .markExternalOverride
        }
        if expiresAt > now {
            return .resumeTimer(expiresAt: expiresAt)
        } else {
            return .restoreSleepNow
        }
    }

    /// Determines whether the Mac should be put to sleep immediately after a timer expires
    /// and `pmset -a disablesleep 0` has been applied.
    ///
    /// Clearing `disablesleep` while the lid is already closed does not retroactively trigger
    /// clamshell sleep on macOS. Sleep immediately whenever the lid is closed, except in
    /// native clamshell desktop mode (external display connected while on AC power).
    public static func shouldSleepOnExpiry(
        isLidClosed: Bool,
        hasExternalDisplay: Bool,
        isOnACPower: Bool
    ) -> Bool {
        isLidClosed && !(hasExternalDisplay && isOnACPower)
    }
}
