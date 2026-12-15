import SwiftUI

/// The daily reminder toggle and time, with the denied-notifications note. Used by the wizard's Daily load step
/// and Account › Reminders; the caller owns the values and what saving means.
struct ReminderSettingsForm: View {
    @Binding var enabled: Bool
    /// Minutes after midnight.
    @Binding var minutes: Int
    let denied: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    private var time: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            VStack(spacing: 0) {
                Toggle("Remind me to study", isOn: $enabled)
                    .tint(Color.appAccentStrong)
                    .padding(AppSpacing.m)
                    .frame(minHeight: 56)
                    .accessibilityIdentifier("reminderToggle")
                if enabled {
                    Rectangle()
                        .fill(Color.appBorder)
                        .frame(height: 1)
                        .padding(.leading, AppSpacing.m)
                        .accessibilityHidden(true)
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
                        : AnyLayout(HStackLayout())
                    layout {
                        Text("Remind at")
                            .accessibilityHidden(true)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
                        DatePicker("Remind at", selection: time, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .accessibilityIdentifier("reminderTime")
                    }
                    .padding(AppSpacing.m)
                    .frame(minHeight: 56)
                }
            }
            .cardStyle(cornerRadius: AppRadius.card)
            if enabled {
                if denied {
                    CalmNote(text: String(localized: "Notifications are off in Settings"), style: .warning)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.appAccentText)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("reminderOpenSettings")
                } else {
                    Text("Every day at \(time.wrappedValue.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                        .accessibilityIdentifier("reminderCaption")
                }
            }
        }
    }
}
