import SwiftUI

struct SeerrSettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(SeerrSessionStore.self) private var seerr

    /// Includes TMDB's attribution, required by its API terms.
    static let serverFooter: LocalizedStringKey = "Seerr and Jellyseerr instances using the standard /api/v1 API are supported. Artwork comes from TMDB through Seerr. This product uses the TMDB API but is not endorsed or certified by TMDB."

    @State private var serverAddress = ""
    @State private var headers: [CustomHTTPHeader] = []
    @State private var username = ""
    @State private var password = ""
    @State private var quickConnectCode: String?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var pollTask: Task<Void, Never>?
    @State private var pendingConfirmation: Confirmation?

    private let suggestedAddress: String?

    init(suggestedAddress: String? = nil) {
        self.suggestedAddress = suggestedAddress
    }

    var body: some View {
        #if os(tvOS)
        confirms(settings, when: Binding(
            get: { pendingConfirmation != nil },
            set: { if !$0 { pendingConfirmation = nil } }
        ))
        #else
        settings
        #endif
    }

    private var settings: some View {
        Group {
            #if os(tvOS)
            TVSettingsPage(
                "Seerr",
                description: "Connect this Jellyfin user to Seerr for discovery, requests, and permission-based moderation. Lagoon never stores your Jellyfin password."
            ) {
                tvContent
            }
            #else
            touchContent
                .navigationTitle("Seerr")
            #endif
        }
        .task(id: session.activeAccount?.id) {
            let saved = seerr.suggestedServerAddress(for: session.activeAccount)
            serverAddress = saved.isEmpty ? suggestedAddress ?? "" : saved
        }
        .onDisappear { pollTask?.cancel() }
    }

    /// On iOS each confirmation hangs off its own button, so its popover
    /// points at that button rather than at the whole page.
    private func confirms(_ content: some View, when presented: Binding<Bool>) -> some View {
        content.confirmationDialog(
            confirmationTitle,
            isPresented: presented,
            titleVisibility: .visible
        ) {
            if pendingConfirmation == .disconnect {
                Button("Disconnect Account", role: .destructive) {
                    pendingConfirmation = nil
                    Task { await seerr.disconnect() }
                }
            } else if pendingConfirmation == .changeServer {
                Button("Change Server", role: .destructive) {
                    pendingConfirmation = nil
                    changeServer()
                }
            }
            Button("Cancel", role: .cancel) {
                pendingConfirmation = nil
            }
        } message: {
            Text(confirmationMessage)
        }
    }

    #if os(tvOS)
    @ViewBuilder
    private var tvContent: some View {
        TVSettingsSection(
            "Server",
            footer: Self.serverFooter
        ) {
            if let url = seerr.configuredURL {
                ServerConnectionInfoView(url: url)
                if let version = seerr.status?.version {
                    TVSettingsInfoRow("Version", value: version)
                }
            } else {
                TextField("Seerr server address", text: $serverAddress)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("settings.seerr.server")

                Button(action: connect) {
                    workingLabel("Connect")
                }
                .buttonStyle(.glass)
                .disabled(serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                .accessibilityIdentifier("settings.seerr.connect")
            }
        }

        if seerr.configuredURL == nil {
            TVSettingsSection("Custom Headers", footer: CustomHeaderFields.footer) {
                CustomHeaderFields(headers: $headers, identifierPrefix: "settings.seerr")
                    .buttonStyle(.glass)
            }
        }

        if seerr.isConfigured {
            TVSettingsSection("Jellyfin Account") {
                if let user = seerr.user {
                    TVSettingsInfoRow("User", value: user.name)
                    TVSettingsInfoRow("Access", value: permissionSummary(for: user))
                    Button("Disconnect Seerr Account") {
                        pendingConfirmation = .disconnect
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("settings.seerr.disconnect")
                } else {
                    authenticationControls
                }
            }

            TVSettingsSection("Server Actions") {
                Button("Change Seerr Server", role: .destructive) {
                    pendingConfirmation = .changeServer
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("settings.seerr.changeServer")
            }
        }

        errorLabel
    }
    #endif

    #if !os(tvOS)
    private var touchContent: some View {
        ThemedForm {
            Section {
                if let url = seerr.configuredURL {
                    ServerConnectionInfoView(url: url)
                    if let version = seerr.status?.version {
                        LabeledContent("Version", value: version)
                            .accessibilityIdentifier("settings.seerr.version")
                    }
                } else {
                    TextField("Seerr server address", text: $serverAddress)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("settings.seerr.server")
                    Button("Connect", action: connect)
                        .disabled(serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                        .accessibilityIdentifier("settings.seerr.connect")
                }
            } header: {
                Text("Server")
            } footer: {
                Text(Self.serverFooter)
            }

            if seerr.configuredURL == nil {
                Section {
                    CustomHeaderFields(headers: $headers, identifierPrefix: "settings.seerr")
                } header: {
                    Text("Custom Headers")
                } footer: {
                    Text(CustomHeaderFields.footer)
                }
            }

            if let errorMessage = errorMessage ?? seerr.errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                    if seerr.localNetworkAccessDenied {
                        LocalNetworkRecoveryView()
                        Button("Try Again", action: connect)
                            .disabled(isWorking)
                            .accessibilityIdentifier("settings.seerr.retry")
                    }
                }
            }

            if seerr.isConfigured {
                Section("Jellyfin Account") {
                    if let user = seerr.user {
                        LabeledContent("User", value: user.name)
                        LabeledContent("Access", value: permissionSummary(for: user))
                        confirming(.disconnect, from: Button("Disconnect Seerr Account", role: .destructive) {
                            pendingConfirmation = .disconnect
                        })
                    } else {
                        authenticationControls
                    }
                }

                Section {
                    confirming(.changeServer, from: Button("Change Seerr Server", role: .destructive) {
                        pendingConfirmation = .changeServer
                    })
                }
            }


        }
    }

    private func confirming(_ kind: Confirmation, from button: some View) -> some View {
        confirms(button, when: Binding(
            get: { pendingConfirmation == kind },
            set: { if !$0 { pendingConfirmation = nil } }
        ))
    }
    #endif

    @ViewBuilder
    private var authenticationControls: some View {
        if let quickConnectCode {
            QuickConnectCodeView(
                code: quickConnectCode,
                instructions: "Enter this code under Quick Connect in Jellyfin. Lagoon will finish signing in automatically.",
                codeIdentifier: "settings.seerr.quickConnectCode"
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, Metrics.Space.l)
        } else {
            // Password-free: Lagoon approves a Quick Connect code itself.
            Button("Use This Jellyfin Account", action: signInUsingJellyfin)
                #if os(tvOS)
                .buttonStyle(.glass)
                #endif
                .disabled(isWorking)
                .accessibilityIdentifier("settings.seerr.useJellyfinAccount")

            Button("Approve on Another Device", action: startQuickConnect)
                #if os(tvOS)
                .buttonStyle(.glass)
                #endif
                .disabled(isWorking)
                .accessibilityIdentifier("settings.seerr.quickConnect")

            Text("Or sign in once for older Jellyseerr servers")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, Metrics.Space.l)

            TextField("Jellyfin username", text: $username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("settings.seerr.username")
            SecureField("Jellyfin password", text: $password)
                .textContentType(.password)
                .accessibilityIdentifier("settings.seerr.password")
            Button(action: passwordSignIn) {
                workingLabel("Sign In")
            }
            #if os(tvOS)
            .buttonStyle(.glass)
            #endif
            .disabled(username.isEmpty || isWorking)
            .accessibilityIdentifier("settings.seerr.signIn")
        }
    }

    @ViewBuilder
    private var errorLabel: some View {
        #if os(tvOS)
        if let errorMessage = errorMessage ?? seerr.errorMessage {
            Text(errorMessage)
                .font(.callout)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("settings.seerr.error")
        }
        #endif
    }

    private func workingLabel(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            if isWorking { ProgressView() }
        }
        .frame(maxWidth: .infinity)
    }

    private func connect() {
        guard !isWorking else { return }
        // A saved connection may restore after the prefill. Retry it when the field is empty.
        let input = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = input.isEmpty ? seerr.configuredURL?.absoluteString ?? "" : input
        // Saved before the first request, which the proxy answers too.
        let undoHeaders: @Sendable () -> Void
        do {
            undoHeaders = try ServerHeaderStore.shared.stage(headers, for: address, service: .seerr)
        } catch let problem as CustomHTTPHeader.Problem {
            errorMessage = problem.message
            return
        } catch {
            errorMessage = "Lagoon couldn't save the custom headers. Try again."
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await seerr.connect(to: address)
                serverAddress = seerr.configuredURL?.absoluteString ?? serverAddress
                headers = []
            } catch {
                undoHeaders()
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private var confirmationTitle: String {
        switch pendingConfirmation {
        case .disconnect: "Disconnect Seerr Account?"
        case .changeServer: "Change Seerr Server?"
        case nil: "Confirm Action"
        }
    }

    private var confirmationMessage: String {
        switch pendingConfirmation {
        case .disconnect:
            "You’ll need to connect this Jellyfin user to Seerr again before making requests."
        case .changeServer:
            "This removes the saved Seerr server and account connection from Lagoon."
        case nil:
            ""
        }
    }

    private func changeServer() {
        pollTask?.cancel()
        Task {
            await seerr.forgetServer()
            serverAddress = seerr.suggestedServerAddress(for: session.activeAccount)
            quickConnectCode = nil
        }
    }

    private func signInUsingJellyfin() {
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                try await seerr.signInUsingJellyfin(session.client)
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startQuickConnect() {
        guard pollTask == nil, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        pollTask = Task {
            defer {
                isWorking = false
                pollTask = nil
            }
            do {
                let result = try await seerr.startQuickConnect()
                try Task.checkCancellation()
                quickConnectCode = result.code
                for _ in 0..<150 {
                    try await Task.sleep(for: .seconds(2))
                    if try await seerr.pollQuickConnect(secret: result.secret) {
                        quickConnectCode = nil
                        return
                    }
                }
                throw SeerrError.server(408, "Quick Connect expired. Start it again for a new code.")
            } catch is CancellationError {
                quickConnectCode = nil
            } catch {
                errorMessage = error.localizedDescription
                quickConnectCode = nil
            }
        }
    }

    private func passwordSignIn() {
        guard !username.isEmpty, !isWorking else { return }
        let submittedUsername = username
        let submittedPassword = password
        password = ""
        pollTask?.cancel()
        quickConnectCode = nil
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await seerr.signIn(username: submittedUsername, password: submittedPassword)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func permissionSummary(for user: SeerrUser) -> String {
        if user.canManageRequests { return "Request Manager" }
        let movie = user.canRequest(.movie)
        let shows = user.canRequest(.tv)
        if movie && shows { return "Movies & Shows" }
        if movie { return "Movies" }
        if shows { return "Shows" }
        return "View Only"
    }
}

private enum Confirmation {
    case disconnect
    case changeServer
}
