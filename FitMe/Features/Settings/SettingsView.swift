import SwiftUI

struct SettingsView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(AIConsentModel.self) private var consent
    @Environment(CaptureModel.self) private var capture
    @Environment(\.modelContext) private var modelContext
    @State private var model: SettingsModel?
    @State private var export: ClosetExportModel?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    YourStyleSection()
                    TemperatureFeelSection()
                    AIConsentSection(consent: consent, offersStudio: dependencies.studio != nil) {
                        Task { await capture.makeWaitingStudioPhotos() }
                    }
                    switch dependencies.claudeAccess {
                    case .ownKey:
                        if let model {
                            APIKeySection(model: model)
                        }
                    case .proxy:
                        Section("Claude") {
                            Text("Tagging and the stylist are included. There's nothing to set up.")
                                .foregroundStyle(Theme.inkMuted)
                        }
                    case .unavailable:
                        Section("Claude") {
                            Text("Claude isn't set up in this version. You can still tag clothes by hand.")
                                .foregroundStyle(Theme.inkMuted)
                        }
                    }
                    if let export, model?.showsExport == true {
                        ClosetExportSection(model: export)
                    }
                    #if STAGING
                    DemoClosetSection()
                    #endif
                    Section("About") {
                        LabeledContent("Environment", value: AppEnvironment.current.displayName)
                        LabeledContent("Version", value: AppEnvironment.versionDescription)
                        Link("Privacy policy", destination: PrivacyLinks.policy)
                        Link("Help and contact", destination: PrivacyLinks.support)
                    }
                }
                .editorialRow()
            }
            .editorialCanvas()
            .tint(Theme.terracotta)
            .navigationTitle("Settings")
            .closetExportSheet(export)
        }
        .task {
            if model == nil {
                model = SettingsModel(secrets: dependencies.secrets, exportVisibility: dependencies.exportVisibility)
            }
            if export == nil {
                export = ClosetExportModel(container: modelContext.container)
            }
            await model?.loadExportVisibility()
        }
    }
}

/// The Claude permission asked at first launch, changeable here.
private struct AIConsentSection: View {
    let consent: AIConsentModel
    let offersStudio: Bool
    /// Studio photos were just turned on: the photos waiting for them are sent.
    let onStudioOn: () -> Void

    var body: some View {
        Section {
            Toggle("Use Claude", isOn: Binding(
                get: { consent.isAllowed },
                set: { allowed in answering { $0.answer(allowed: allowed) } }
            ))
            // Its own answer, kept while Claude is off: on again, the chat is as it was.
            Toggle(isOn: Binding(
                get: { consent.chatMaySend },
                set: { consent.answerChat(allowed: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stylist chat")
                    Text("What you write and any photos you attach go to Claude.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .disabled(!consent.isAllowed)
            // Its own answer (it's another company's AI), kept while Claude is off. Claude finds the piece it's drawn
            // from, so with Claude off it can't be on.
            if offersStudio {
                Toggle(isOn: Binding(
                    get: { consent.studioMaySend },
                    set: { allowed in answering { $0.answerStudio(allowed: allowed) } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Studio photos")
                        Text(consent.isAllowed
                            ? "Photos of clothes you add go to Gemini, Google's AI, to be redrawn, and with the "
                            + "studio photo to Claude, Anthropic's AI, to check it's the same piece."
                            : "Needs Use Claude on: Claude finds the piece in each photo.")
                            .font(.footnote)
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                .disabled(!consent.isAllowed)
            }
        } header: {
            Text("AI")
        } footer: {
            Text("Claude, Anthropic's AI, tags the photos you add or check before you buy, and powers the stylist. It "
                + "receives your clothing photos and descriptions. Off, you tag clothes yourself; outfit suggestions "
                + "still work. Studio photos redraw the pieces you add with Google's AI, and Claude checks each one is "
                + "the same piece; off, FitMe cleans up your photos on your iPhone.")
        }
    }

    private func answering(_ answer: (AIConsentModel) -> Void) {
        if consent.turnsOnStudio(answering: answer) {
            onStudioOn()
        }
    }
}

private struct APIKeySection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section {
            if let hint = model.savedKeyHint {
                LabeledContent("Saved key", value: hint)
                Button("Remove key", role: .destructive, action: model.removeKey)
            }
            SecureField(model.savedKeyHint == nil ? "Paste API key" : "Replace API key", text: $model.apiKeyDraft)
                .textContentType(.password)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Save key", action: model.saveKey)
                .disabled(!model.canSave)
            if let error = model.errorMessage {
                Text(error).foregroundStyle(Theme.terracotta)
            }
        } header: {
            Text("Claude API key")
        } footer: {
            Text("Used for tagging items and styling advice. Stored only in this device's Keychain.")
        }
    }
}

#if DEBUG
#Preview {
    SettingsView()
        .environment(\.dependencies, .preview())
        .environment(PreviewData.captureModel)
        .environment(AIConsentModel(store: PreviewConsent()))
        .environment(PreviewData.temperatureUnit)
        .modelContainer(PreviewData.container)
}
#endif
