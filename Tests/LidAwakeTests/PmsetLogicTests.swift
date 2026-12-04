import Foundation
import LidAwakeCore
import XCTest

final class PmsetLogicTests: XCTestCase {
    func testParseSleepDisabledFromMacOSOutput() {
        let normalOutput = """
        System-wide power settings:
        Currently in use:
         SleepDisabled\t\t0
         Sleep On Power Button 1
         hibernatefile        /var/vm/sleepimage
         sleep                0 (sleep prevented by sharingd)
        """
        XCTAssertEqual(PmsetLogic.parseSleepDisabled(from: normalOutput), false)

        let disabledOutput = """
        System-wide power settings:
        Currently in use:
         SleepDisabled        1
         displaysleep         10
        """
        XCTAssertEqual(PmsetLogic.parseSleepDisabled(from: disabledOutput), true)
    }

    func testParseSleepDisabledReturnsNilWhenMissing() {
        let missingOutput = """
        System-wide power settings:
         displaysleep         10
        """
        XCTAssertNil(PmsetLogic.parseSleepDisabled(from: missingOutput))
    }

    func testUsernameValidationAndSudoersRule() {
        XCTAssertTrue(PmsetLogic.isValidUsername("nicolastrondle"))
        XCTAssertTrue(PmsetLogic.isValidUsername("user_1.test-2"))

        XCTAssertFalse(PmsetLogic.isValidUsername(""))
        XCTAssertFalse(PmsetLogic.isValidUsername("-baduser"))
        XCTAssertFalse(PmsetLogic.isValidUsername("user;rm -rf /"))
        XCTAssertFalse(PmsetLogic.isValidUsername("user\nALL=(ALL) NOPASSWD: ALL"))
        XCTAssertFalse(PmsetLogic.isValidUsername("user with spaces"))

        let rule = PmsetLogic.sudoersRule(for: "alice")
        XCTAssertNotNil(rule)
        XCTAssertTrue(
            rule?.contains("alice ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset sleepnow") == true
        )
        XCTAssertNil(PmsetLogic.sudoersRule(for: "alice;id"))
    }

    func testCountdownFormatting() {
        XCTAssertEqual(PmsetLogic.formatCountdown(0), "00:00")
        XCTAssertEqual(PmsetLogic.formatCountdown(-5), "00:00")
        XCTAssertEqual(PmsetLogic.formatCountdown(0.2), "00:01")
        XCTAssertEqual(PmsetLogic.formatCountdown(59), "00:01")
        XCTAssertEqual(PmsetLogic.formatCountdown(60), "00:01")
        XCTAssertEqual(PmsetLogic.formatCountdown(61), "00:02")
        XCTAssertEqual(PmsetLogic.formatCountdown(45 * 60), "00:45")
        XCTAssertEqual(PmsetLogic.formatCountdown(3599), "01:00")
        XCTAssertEqual(PmsetLogic.formatCountdown(3600), "01:00")
        XCTAssertEqual(PmsetLogic.formatCountdown(3661), "01:02")
        XCTAssertEqual(PmsetLogic.formatCountdown(90 * 60), "01:30")
    }

    func testReconcileTransitions() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let future = now.addingTimeInterval(600)
        let past = now.addingTimeInterval(-10)

        XCTAssertEqual(
            PmsetLogic.reconcile(systemSleepDisabled: false, savedExpiresAt: future, now: now),
            .clearTimer
        )
        XCTAssertEqual(
            PmsetLogic.reconcile(systemSleepDisabled: true, savedExpiresAt: future, now: now),
            .resumeTimer(expiresAt: future)
        )
        XCTAssertEqual(
            PmsetLogic.reconcile(systemSleepDisabled: true, savedExpiresAt: past, now: now),
            .restoreSleepNow
        )
        XCTAssertEqual(
            PmsetLogic.reconcile(systemSleepDisabled: true, savedExpiresAt: nil, now: now),
            .markExternalOverride
        )
    }

    func testShouldSleepOnExpiry() {
        // Lid open: never force sleep
        XCTAssertFalse(PmsetLogic.shouldSleepOnExpiry(isLidClosed: false, hasExternalDisplay: false, isOnACPower: false))
        XCTAssertFalse(PmsetLogic.shouldSleepOnExpiry(isLidClosed: false, hasExternalDisplay: false, isOnACPower: true))
        XCTAssertFalse(PmsetLogic.shouldSleepOnExpiry(isLidClosed: false, hasExternalDisplay: true, isOnACPower: false))
        XCTAssertFalse(PmsetLogic.shouldSleepOnExpiry(isLidClosed: false, hasExternalDisplay: true, isOnACPower: true))

        // Lid closed without external display: always sleep (both battery and AC)
        XCTAssertTrue(PmsetLogic.shouldSleepOnExpiry(isLidClosed: true, hasExternalDisplay: false, isOnACPower: false))
        XCTAssertTrue(PmsetLogic.shouldSleepOnExpiry(isLidClosed: true, hasExternalDisplay: false, isOnACPower: true))

        // Lid closed with external display: sleep on battery, stay awake in native AC clamshell mode
        XCTAssertTrue(PmsetLogic.shouldSleepOnExpiry(isLidClosed: true, hasExternalDisplay: true, isOnACPower: false))
        XCTAssertFalse(PmsetLogic.shouldSleepOnExpiry(isLidClosed: true, hasExternalDisplay: true, isOnACPower: true))
    }
}
