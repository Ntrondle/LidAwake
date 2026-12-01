import AppKit
import LidAwakeCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var manager: SleepManager
    let onQuit: () -> Void

    @State private var customHours: Int = 0
    @State private var customMinutes: Int = 45
    @State private var isEditingCustom: Bool = false
    @State private var showOptions: Bool

    init(
        manager: SleepManager,
        initialShowOptions: Bool = false,
        onQuit: @escaping () -> Void
    ) {
        self.manager = manager
        self._showOptions = State(initialValue: initialShowOptions)
        self.onQuit = onQuit
    }

    private let presetColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private let presetGridHeight: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !manager.isPasswordlessConfigured {
                passwordlessSetupBanner
            }

            mainContentSection

            if let errorMessage = manager.errorMessage {
                feedbackBanner(text: errorMessage, isError: true)
            }

            Divider()

            optionsSection

            Divider()

            footerSection
        }
        .padding(16)
        .frame(width: 320)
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

    private var activeAccentLabelColor: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(red: 1.0, green: 0.66, blue: 0.22, alpha: 1.0)
            } else {
                return NSColor(red: 0.68, green: 0.28, blue: 0.0, alpha: 1.0)
            }
        })
    }

    private var activeButtonTint: Color {
        Color(red: 0.85, green: 0.40, blue: 0.02)
    }

    private var activeTimerCard: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("LID-CLOSED SLEEP DISABLED")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(activeAccentLabelColor)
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
            .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(activeAccentLabelColor.opacity(0.22), lineWidth: 1)
            )

            HStack(spacing: 8) {
                ForEach(TimerPreset.extensions) { ext in
                    Button {
                        manager.extendTimer(by: ext.seconds)
                    } label: {
                        Text(ext.title)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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
                        .fontWeight(.semibold)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(activeButtonTint)
                )
            }
            .buttonStyle(.plain)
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
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(red: 0.82, green: 0.16, blue: 0.14))
                    )
            }
            .buttonStyle(.plain)
            .disabled(manager.isBusy)

            Text("Or attach a safety timer:")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            presetOrCustomGrid { duration in
                manager.attachTimerToExternalOverride(for: duration)
            }
        }
    }

    private var startTimerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Disable Lid-Closed Sleep For")
                .font(.subheadline.weight(.semibold))

            presetOrCustomGrid { duration in
                Task { await manager.disableSleep(for: duration) }
            }
        }
    }

    /// 3x2 preset grid where the 6th slot ("Custom") switches in-place without changing popover size.
    private func presetOrCustomGrid(onSelect: @escaping (TimeInterval) -> Void) -> some View {
        Group {
            if isEditingCustom {
                VStack(spacing: 8) {
                    HStack(spacing: 14) {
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
                    }

                    HStack(spacing: 8) {
                        Button {
                            isEditingCustom = false
                        } label: {
                            Text("Cancel")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            let duration = TimeInterval(customHours * 3600 + customMinutes * 60)
                            isEditingCustom = false
                            onSelect(duration)
                        } label: {
                            Text("Start")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manager.isBusy || (customHours == 0 && customMinutes == 0))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                LazyVGrid(columns: presetColumns, spacing: 8) {
                    ForEach(TimerPreset.defaults) { preset in
                        Button {
                            onSelect(preset.seconds)
                        } label: {
                            Text(preset.title)
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(manager.isBusy)
                    }

                    Button {
                        isEditingCustom = true
                    } label: {
                        Text("Custom")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(manager.isBusy)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: presetGridHeight)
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
            Spacer()

            Button("Quit LidAwake") {
                onQuit()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
