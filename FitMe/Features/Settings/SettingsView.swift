import SwiftUI

struct SettingsView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(AIConsentModel.self) private var consent
    @State private var model: SettingsModel?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    YourStyleSection()
                    TemperatureFeelSection()
                    AIConsentSection(consent: consent)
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
        }
        .task {
            if model == nil {
                model = SettingsModel(secrets: dependencies.secrets)
            }
        }
    }
}

/// The Claude permission asked at first launch, changeable here.
private struct AIConsentSection: View {
    let consent: AIConsentModel

    var body: some View {
        Section {
            Toggle("Use Claude", isOn: Binding(get: { consent.isAllowed }, set: { consent.answer(allowed: $0) }))
            // Its own answer, kept while Claude is off: on again, the chat is as it was.
            Toggle(isOn: Binding(
                get: { consent.chatMaySend },
                set: { consent.answerChat(allowed: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stylist chat")
                    Text("What you write and any photo you attach go to Claude.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .disabled(!consent.isAllowed)
        } header: {
            Text("AI")
        } footer: {
            Text("Claude, Anthropic's AI, tags the photos you add or check before you buy, and powers the stylist. It "
                + "receives your clothing photos and descriptions. Off, you tag clothes yourself; outfit suggestions "
                + "still work.")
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
        .modelContainer(PreviewData.container)
}
#endif
