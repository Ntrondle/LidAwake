import AppKit
import LidAwakeCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var manager: SleepManager
    let onQuit: () -> Void

    @State private var customHours: Int = 0
    @State private var customMinutes: Int = 45
    @State private var showOptions: Bool = false

    private let presetColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if !manager.isPasswordlessConfigured {
                passwordlessSetupBanner
            }

            mainContentSection

            if let errorMessage = manager.errorMessage {
                feedbackBanner(text: errorMessage, isError: true)
            } else if let statusMessage = manager.statusMessage {
                feedbackBanner(text: statusMessage, isError: false)
            }

            Divider()

            optionsSection

            Divider()

            footerSection
        }
        .padding(16)
        .frame(width: 320)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(statusColor.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: manager.menuBarSymbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("LidAwake")
                    .font(.headline)
                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusBadge
        }
    }

    private var statusColor: Color {
        if manager.isExternalOverride {
            return .red
        } else if manager.isSleepDisabled {
            return .orange
        } else {
            return .green
        }
    }

    private var statusSubtitle: String {
        if manager.isSleepDisabled {
            return "disablesleep = 1 (lid stays awake)"
        } else {
            return "disablesleep = 0 (normal sleep)"
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(badgeLabel)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(statusColor.opacity(0.12), in: Capsule())
    }

    private var badgeLabel: String {
        if manager.isExternalOverride {
            return "No Timer"
        } else if manager.isSleepDisabled {
            return "Awake"
        } else {
            return "Normal"
        }
    }

    // MARK: - Passwordless Setup Banner

    private var passwordlessSetupBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.blue)
                Text("Enable Automatic Timer")
                    .font(.subheadline.weight(.semibold))
            }
            Text("Approve once so LidAwake can run pmset without a password — ensuring sleep re-enables even when the lid is closed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await manager.installPasswordlessHelper() }
            } label: {
                HStack {
                    if manager.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("Set Up Passwordless Toggle")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(manager.isBusy)
        }
        .padding(10)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.blue.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContentSection: some View {
        if manager.hasActiveTimer {
            activeTimerCard
        } else if manager.isExternalOverride {
            externalOverrideCard
        } else {
            startTimerSection
        }
    }

    private var activeTimerCard: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("LID-CLOSED SLEEP DISABLED")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .tracking(0.6)

                Text(manager.formattedCountdown)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()

                if let clockTime = manager.formattedExpiryClockTime {
                    Text("Normal sleep resumes at \(clockTime)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                ForEach(TimerPreset.extensions) { ext in
                    Button(ext.title) {
                        manager.extendTimer(by: ext.seconds)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .disabled(manager.isBusy)
                }
            }

            Button {
                Task { await manager.reEnableNormalSleep() }
            } label: {
                HStack(spacing: 6) {
                    if manager.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "moon.zzz.fill")
                    }
                    Text("Re-enable Normal Sleep Now")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.large)
            .disabled(manager.isBusy)
        }
    }

    private var externalOverrideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Sleep Disabled Outside LidAwake", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                Text("pmset disablesleep is currently 1 with no timer limit set.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                Task { await manager.reEnableNormalSleep() }
            } label: {
                Label("Re-enable Normal Sleep Now", systemImage: "moon.zzz.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(manager.isBusy)

            Text("Or attach a safety timer:")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: presetColumns, spacing: 8) {
                ForEach(TimerPreset.defaults) { preset in
                    Button(preset.title) {
                        manager.attachTimerToExternalOverride(for: preset.seconds)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .disabled(manager.isBusy)
                }
            }
        }
    }

    private var startTimerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Disable Lid-Closed Sleep For")
                .font(.subheadline.weight(.semibold))

            LazyVGrid(columns: presetColumns, spacing: 8) {
                ForEach(TimerPreset.defaults) { preset in
                    Button {
                        Task { await manager.disableSleep(for: preset.seconds) }
                    } label: {
                        Text(preset.title)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(manager.isBusy)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Limit")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Stepper(value: $customHours, in: 0...23) {
                        Text("\(customHours)h")
                            .monospacedDigit()
                            .frame(minWidth: 28, alignment: .trailing)
                    }
                    .controlSize(.small)

                    Stepper(value: $customMinutes, in: 0...55, step: 5) {
                        Text("\(customMinutes)m")
                            .monospacedDigit()
                            .frame(minWidth: 32, alignment: .trailing)
                    }
                    .controlSize(.small)

                    Spacer(minLength: 4)

                    Button("Start") {
                        let duration = TimeInterval(customHours * 3600 + customMinutes * 60)
                        Task { await manager.disableSleep(for: duration) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(manager.isBusy || (customHours == 0 && customMinutes == 0))
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Feedback

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .secondary)
                .font(.caption)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? .red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (isError ? Color.red : Color.primary).opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    // MARK: - Options

    private var optionsSection: some View {
        DisclosureGroup("Options", isExpanded: $showOptions) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Re-enable sleep when quitting", isOn: $manager.reEnableOnQuit)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                Toggle("Timer notifications", isOn: $manager.notificationsEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { manager.launchAtLogin },
                        set: { manager.setLaunchAtLogin($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)

                Divider()
                    .padding(.vertical, 2)

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Passwordless Rule")
                            .font(.caption.weight(.medium))
                        Text(manager.isPasswordlessConfigured ? "Installed (\(PmsetLogic.sudoersPath))" : "Not installed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if manager.isPasswordlessConfigured {
                        Button("Remove") {
                            Task { await manager.removePasswordlessHelper() }
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .disabled(manager.isBusy)
                    } else {
                        Button("Install") {
                            Task { await manager.installPasswordlessHelper() }
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .disabled(manager.isBusy)
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption.weight(.medium))
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button {
                Task { await manager.refreshFromSystem(reconcileSavedTimer: false) }
            } label: {
                Label("Sync", systemImage: "arrow.clockwise")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(manager.isBusy)

            Spacer()

            Button("Quit LidAwake") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
