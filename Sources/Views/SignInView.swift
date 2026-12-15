import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    var onDone: (() -> Void)?

    @State private var subdomain = ""
    @State private var apiKey = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            Text("ʕ•ᴥ•ʔ").font(.system(size: 40))
            Text("Connect your Bear blog").font(.title2.bold())
            Text("Generate a key in your dashboard → Settings → API. Use your Bear subdomain, even if you have a custom domain.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)

            Form {
                TextField("Subdomain", text: $subdomain, prompt: Text("yourblog"))
                SecureField("API key", text: $apiKey)
            }
            .frame(maxWidth: 380)

            if let error {
                Text(error).foregroundStyle(.red).font(.callout).frame(maxWidth: 380)
            }

            HStack {
                if let onDone { Button("Cancel", action: onDone).keyboardShortcut(.cancelAction) }
                Button {
                    Task { await signIn() }
                } label: {
                    if working { ProgressView().controlSize(.small) } else { Text("Sign In") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(subdomain.isEmpty || apiKey.isEmpty || working)
            }
            Text("The key is stored in your macOS Keychain.").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func signIn() async {
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.signIn(subdomain: subdomain, apiKey: apiKey)
            onDone?()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
