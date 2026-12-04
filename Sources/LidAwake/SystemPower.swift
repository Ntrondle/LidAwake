import CoreGraphics
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import LidAwakeCore

enum SystemPower {
    /// Returns `true` when the laptop lid (clamshell) is physically closed.
    /// Returns `false` if open or on desktop Macs without a clamshell sensor.
    static func isLidClosed() -> Bool {
        readRootDomainBool(key: kAppleClamshellStateKey) ?? false
    }

    /// Reads the kernel `IOPMrootDomain` `SleepDisabled` boolean directly.
    static func isKernelSleepDisabled() -> Bool? {
        readRootDomainBool(key: "SleepDisabled")
    }

    /// Returns `true` if at least one non-built-in (external) display is online.
    static func hasExternalDisplay() -> Bool {
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return false
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetOnlineDisplayList(displayCount, &displays, &displayCount) == .success else {
            return false
        }
        return displays.prefix(Int(displayCount)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    /// Returns `true` when the Mac is currently running on AC power.
    static func isOnACPower() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let powerType = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String? else {
            return false
        }
        return powerType == kIOPMACPowerKey
    }

    /// Whether the Mac should be put to sleep immediately after LidAwake re-enables normal sleep.
    static func shouldSleepNowOnExpiry() -> Bool {
        PmsetLogic.shouldSleepOnExpiry(
            isLidClosed: isLidClosed(),
            hasExternalDisplay: hasExternalDisplay(),
            isOnACPower: isOnACPower()
        )
    }

    /// Waits briefly for `IOPMrootDomain` to reflect `SleepDisabled == false` after `pmset -a disablesleep 0`.
    static func waitUntilSleepEnabled(timeout: TimeInterval = 2.0) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isKernelSleepDisabled() == false {
                return
            }
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms
        }
    }

    /// Requests an immediate system sleep without requiring admin elevation when running as the console user,
    /// falling back to `pmset sleepnow` and finally passwordless `sudo -n pmset sleepnow`.
    static func sleepSystemNow() async -> Bool {
        // 1. Direct IOKit call (no subprocess, works for the console user even with lid closed / screen locked)
        let ioKitSucceeded: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let port = IOPMFindPowerManagement(kIOMainPortDefault)
                guard port != 0 else {
                    continuation.resume(returning: false)
                    return
                }
                defer { IOServiceClose(port) }
                let status = IOPMSleepSystem(port)
                continuation.resume(returning: status == kIOReturnSuccess)
            }
        }
        if ioKitSucceeded {
            return true
        }

        // 2. Fallback: unprivileged `pmset sleepnow`
        let directResult = await ShellRunner.run(
            executable: PmsetLogic.pmsetPath,
            arguments: ["sleepnow"]
        )
        if directResult.succeeded {
            return true
        }

        // 3. Last resort: passwordless `sudo -n pmset sleepnow` (if installed in sudoers)
        let sudoResult = await ShellRunner.run(
            executable: "/usr/bin/sudo",
            arguments: ["-n", PmsetLogic.pmsetPath, "sleepnow"]
        )
        return sudoResult.succeeded
    }

    private static func readRootDomainBool(key: String) -> Bool? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let boolVal = prop as? Bool {
            return boolVal
        }
        if let numVal = prop as? NSNumber {
            return numVal.boolValue
        }
        return nil
    }
}
