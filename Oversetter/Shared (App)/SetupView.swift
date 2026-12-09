//
//  SetupView.swift
//  Shared (App)
//
//  The containing app's only screen: is the Safari extension on, and are the
//  Norwegian → English models on this device? Downloading languages needs a
//  session from .translationTask, which the extension process cannot get.
//

import SwiftUI
import Translation

#if os(macOS)
    import SafariServices
#endif

let extensionBundleIdentifier = "com.bhendo.Oversetter.Extension"

private let norwegian = Locale.Language(identifier: "nb")
private let english = Locale.Language(identifier: "en")

struct SetupView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image("LargeIcon")
                .resizable()
                .frame(width: 96, height: 96)
            Text("Oversetter")
                .font(.title2.bold())
            Text(
                "Translates Norwegian web pages to English in Safari. Page text stays on this device."
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            Divider()
            ExtensionStatusView()
            Divider()
            LanguageStatusView()
        }
        .padding(28)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ExtensionStatusView: View {
    #if os(macOS)
        @State private var enabled: Bool?

        var body: some View {
            VStack(spacing: 10) {
                switch enabled {
                case true?:
                    Label("The Safari extension is on.", systemImage: "checkmark.circle.fill")
                case false?:
                    Label("The Safari extension is off.", systemImage: "xmark.circle")
                case nil:
                    Text("Turn on Oversetter in the Extensions section of Safari Settings.")
                }
                Button("Quit and Open Safari Settings…") {
                    SFSafariApplication.showPreferencesForExtension(
                        withIdentifier: extensionBundleIdentifier
                    ) { error in
                        guard error == nil else { return }
                        DispatchQueue.main.async { NSApp.terminate(nil) }
                    }
                }
            }
            .task {
                enabled = try? await SFSafariExtensionManager.stateOfSafariExtension(
                    withIdentifier: extensionBundleIdentifier
                ).isEnabled
            }
        }
    #else
        var body: some View {
            Text(
                "Turn on Oversetter in Settings → Apps → Safari → Extensions. Then tap the extension’s button in Safari on a Norwegian page."
            )
            .multilineTextAlignment(.center)
        }
    #endif
}

private struct LanguageStatusView: View {
    @State private var status: LanguageAvailability.Status?
    @State private var download: TranslationSession.Configuration?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 10) {
            switch status {
            case nil:
                ProgressView().controlSize(.small)
            case .installed?:
                Label(
                    "Norwegian → English is ready on this device.",
                    systemImage: "checkmark.circle.fill")
            case .supported?:
                Text("Norwegian → English needs a one-time download.")
                Button("Download Languages…") {
                    if download == nil {
                        download = .init(
                            source: norwegian, target: english, preferredStrategy: .highFidelity)
                    } else {
                        download?.invalidate()  // re-runs the task after a cancelled download
                    }
                }
            case .unsupported?:
                Text(
                    "This device can’t translate Norwegian. Norwegian uses the Apple Intelligence translation models: turn on Apple Intelligence in Settings, then reopen this app."
                )
                .multilineTextAlignment(.center)
            @unknown default:
                Text("Unknown language status.")
            }
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .task { await refresh() }
        .translationTask(download) { session in
            do {
                try await session.prepareTranslation()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            await refresh()
        }
    }

    private func refresh() async {
        status = await LanguageAvailability(preferredStrategy: .highFidelity).status(
            from: norwegian, to: english)
    }
}
