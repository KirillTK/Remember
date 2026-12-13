import PhotosUI
import SwiftUI

/// The feedback sheet: sign-in prompt, the form (topic, message, attachments), sending progress and thanks.
/// All logic lives in `FeedbackStore`; the draft survives closing the sheet for the app session.
struct FeedbackView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(FeedbackStore.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: [PhotosPickerItem] = []
    @ScaledMetric(relativeTo: .largeTitle) private var tileSize: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 140
    @ScaledMetric(relativeTo: .body) private var placeholderTop: CGFloat = 8
    @ScaledMetric(relativeTo: .body) private var placeholderLeading: CGFloat = 5

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.appBackground.ignoresSafeArea())
                .navigationTitle("Feedback")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(auth.isSignedIn ? "Cancel" : "Close") { dismiss() }
                            .tint(Color.appAccentText)
                            .disabled(feedback.isSending)
                    }
                }
        }
        .interactiveDismissDisabled(feedback.isSending)
        // A sent message is finished however the sheet is closed.
        .onDisappear {
            if case .sent = feedback.phase { feedback.finish() }
        }
        .onChange(of: feedback.isSending) { _, sending in
            if sending { AccessibilityNotification.Announcement(String(localized: "Sending…")).post() }
        }
        .sensoryFeedback(trigger: feedback.phase) { _, phase in
            if case .sent = phase { return .success }
            return nil
        }
        .sensoryFeedback(trigger: feedback.notice) { _, notice in
            notice == .videoTooLarge ? .warning : nil
        }
    }

    @ViewBuilder private var content: some View {
        switch auth.state {
        case .unknown:
            ProgressView()
        case .signedOut:
            signedOutState
        case .signedIn(let account):
            switch feedback.phase {
            case .sending(let uploaded, let total):
                sendingState(uploaded: uploaded, total: total)
            case .sent(let fileCount):
                sentState(fileCount: fileCount)
            case .editing, .failed, .rejected:
                form(userID: account.userID)
            }
        }
    }

    // MARK: - Signed out

    private var signedOutState: some View {
        ScrollView {
            VStack(spacing: AppSpacing.m) {
                IconTile("bubble.left.and.text.bubble.right", size: tileSize, font: .largeTitle, radius: AppRadius.card)
                    .padding(.top, AppSpacing.s)
                Text("Sign in to send feedback")
                    .font(.title3.bold())
                    .foregroundStyle(Color.appInk)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("feedbackSignIn")
                Text("Your words stay on this device.")
                    .font(.subheadline)
                    .foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, AppSpacing.xs)
                SignInButtons()
                AuthErrorLine()
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.vertical, AppSpacing.m)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feedbackSignedOut")
        }
    }

    // MARK: - Form

    private func form(userID: UUID) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.m) {
                section("Topic") { categoryChips }
                section("Message") { messageCard }
                section("Screenshots and video") { attachments }
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.vertical, AppSpacing.m)
        }
        .scrollDismissesKeyboard(.interactively)
        // On the container: the add tile disappears when the limit is reached while the load is running.
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await feedback.addPicked(items)
                selection = []
            }
        }
        .safeAreaInset(edge: .bottom) { sendBar(userID: userID) }
        .animation(reduceMotion ? nil : .snappy, value: feedback.phase)
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(title)
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var categoryChips: some View {
        let chips = ForEach(FeedbackCategory.allCases, id: \.self) { chip($0) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AppSpacing.xs) { chips }
            VStack(alignment: .leading, spacing: 0) { chips }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ category: FeedbackCategory) -> some View {
        let selected = feedback.category == category
        return Button {
            feedback.select(category)
        } label: {
            HStack(spacing: AppSpacing.xxs) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                Text(category.title)
            }
            .chipStyle(isSelected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("feedbackCategory_\(category.rawValue)")
    }

    private var messageCard: some View {
        let length = feedback.draft.messageLength
        let atLimit = length >= FeedbackLimits.maxMessage
        return VStack(alignment: .trailing, spacing: AppSpacing.xxs) {
            TextEditor(text: Binding(get: { feedback.message }, set: { feedback.message = $0 }))
                .font(.body)
                .foregroundStyle(Color.appInk)
                .scrollContentBackground(.hidden)
                .frame(minHeight: editorHeight)
                .overlay(alignment: .topLeading) {
                    if feedback.message.isEmpty {
                        Text("What happened or what could be better?")
                            .font(.body)
                            .foregroundStyle(Color.subtleText)
                            .padding(.top, placeholderTop)
                            .padding(.leading, placeholderLeading)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("feedbackMessage")
            Text("\(length) / \(FeedbackLimits.maxMessage)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(atLimit ? Color.appError : Color.subtleText)
                .accessibilityValue(atLimit ? Text("Limit reached") : Text(verbatim: ""))
                .accessibilityIdentifier("feedbackCounter")
        }
        .padding(AppSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Attachments

    private var attachments: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: AppSpacing.s),
                            count: dynamicTypeSize.isAccessibilitySize ? 2 : 3)
        return VStack(alignment: .leading, spacing: AppSpacing.s) {
            LazyVGrid(columns: columns, spacing: AppSpacing.s) {
                ForEach(Array(feedback.draft.slots().enumerated()), id: \.element.attachment.id) { index, item in
                    tile(item.attachment, number: index + 1)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
                if feedback.canAddMore { addTile }
            }
            .animation(reduceMotion ? nil : .snappy, value: feedback.draft.attachments.map(\.id))

            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
                Image(systemName: "info.circle").accessibilityHidden(true)
                Text(feedback.limitHint).fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .foregroundStyle(Color.subtleText)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("feedbackLimitHint")

            if let notice = feedback.notice {
                CalmNote(text: noticeText(notice), style: .warning)
                    .accessibilityIdentifier("feedbackNotice")
            }
        }
    }

    private func noticeText(_ notice: FeedbackStore.Notice) -> String {
        switch notice {
        case .overLimit: String(localized: "Some items were not added: limit is \(FeedbackLimits.maxImages) screenshots and \(FeedbackLimits.maxVideos) video")
        case .videoTooLarge: String(localized: "Video is larger than \(FeedbackLimits.maxVideoMegabytes) MB — pick a shorter clip")
        case .unreadable: String(localized: "Could not add this item")
        }
    }

    private func tile(_ attachment: FeedbackAttachment, number: Int) -> some View {
        let label = attachment.kind == .video
            ? String(localized: "Video, \(Self.durationText(attachment.duration))")
            : String(localized: "Screenshot \(number)")
        return ZStack(alignment: .topTrailing) {
            Color.appSecondarySurface
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let data = attachment.thumbnail, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if attachment.kind == .video {
                        HStack(spacing: AppSpacing.xxs) {
                            Image(systemName: "play.fill")
                            Text(Self.durationText(attachment.duration)).monospacedDigit()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appOnInverse)
                        .padding(.horizontal, AppSpacing.xs)
                        .padding(.vertical, AppSpacing.xxs)
                        .background(Color.appInverseSurface.opacity(0.85), in: Capsule())
                        .padding(AppSpacing.xs)
                        .accessibilityHidden(true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier("feedbackAttachment")
            Button {
                feedback.remove(attachment.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.appOnInverse)
                    .frame(width: 24, height: 24)
                    .background(Color.appInverseSurface, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove attachment")
            .accessibilityIdentifier("feedbackRemoveAttachment")
        }
    }

    private var addTile: some View {
        // The cell sets the tile size; the picker sizes itself to its label, so it fills the tile as an overlay.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .strokeBorder(Color.appBorder, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
            .overlay {
                PhotosPicker(selection: $selection, maxSelectionCount: feedback.pickerLimit,
                             selectionBehavior: .ordered, matching: feedback.pickerFilter, photoLibrary: .shared()) {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .foregroundStyle(Color.appAccentText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add")
                .accessibilityIdentifier("feedbackAddAttachment")
            }
    }

    private static func durationText(_ duration: TimeInterval?) -> String {
        let seconds = Int((duration ?? 0).rounded())
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    // MARK: - Send

    private func sendBar(userID: UUID) -> some View {
        VStack(spacing: AppSpacing.s) {
            switch feedback.phase {
            case .failed:
                CalmNote(text: String(localized: "Couldn't send. Check your connection — your text and files are kept."),
                         style: .warning)
                    .accessibilityIdentifier("feedbackFailure")
            case .rejected:
                CalmNote(text: String(localized: "This message can't be sent. Shorten or change it and try again."),
                         style: .warning)
                    .accessibilityIdentifier("feedbackRejected")
            default:
                EmptyView()
            }
            Button {
                Task { await feedback.send(userID: userID) }
            } label: {
                Text(feedback.phase == .failed ? "Retry" : "Send")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!feedback.canSend)
            .accessibilityIdentifier("feedbackSend")
        }
        .padding(.horizontal, AppSpacing.l)
        .padding(.vertical, AppSpacing.s)
        .background(Color.appBackground)
    }

    private func sendingState(uploaded: Int, total: Int) -> some View {
        VStack(spacing: AppSpacing.m) {
            ProgressView(value: Double(uploaded), total: Double(max(total, 1)))
                .tint(Color.appAccentStrong)
                .frame(maxWidth: 280)
                .accessibilityHidden(true)
            Text("Sending…")
                .font(.headline)
                .foregroundStyle(Color.appInk)
            if total > 0 {
                Text("Uploaded \(uploaded) of \(total)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.subtleText)
            }
        }
        .padding(AppSpacing.l)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedbackSending")
    }

    private func sentState(fileCount: Int) -> some View {
        VStack(spacing: AppSpacing.m) {
            IconTile("checkmark", size: tileSize, font: .largeTitle, radius: AppRadius.card, background: .appMasterySurface, glyph: .appMastery)
            Text("Thank you!")
                .font(.title3.bold())
                .foregroundStyle(Color.appInk)
                .accessibilityIdentifier("feedbackThanks")
            Group {
                if fileCount == 0 {
                    Text("We received your message.")
                } else {
                    Text("We received your message and \(fileCount) files.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.subtleText)
            .multilineTextAlignment(.center)
            Button("Done") {
                feedback.finish()
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("feedbackDone")
            .padding(.top, AppSpacing.s)
        }
        .padding(AppSpacing.l)
        .onAppear {
            AccessibilityNotification.Announcement(String(localized: "Thank you!")).post()
        }
    }
}

#Preview("Signed in") {
    let resources = AppResources.preview
    let auth = AuthStore(backend: StaticAuthBackend(account: StaticAuthBackend.testAccount))
    auth.start()
    return FeedbackView().environment(auth).environment(resources.feedback)
}

#Preview("Signed out") {
    let resources = AppResources.preview
    return FeedbackView().environment(resources.auth).environment(resources.feedback)
}
