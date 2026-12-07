import Foundation
import Observation

/// Owns which server, user and token are active. Server and user live in
/// UserDefaults. The token and device id live in the keychain.
@Observable
final class SessionStore {
    enum Phase {
        /// A fresh install's first screen, before the server.
        case welcome
        case needsServer
        case needsSignIn
        /// Several accounts remembered, none active: the profile picker.
        case choosingAccount
        /// The install's first sign-in, asking a few settings before Home.
        case settingUp
        /// The install's first sign-in, offering Seerr before Home.
        case offeringSeerr
        case signedIn
    }

    private(set) var phase: Phase = .needsServer
    /// Whether the Seerr offer follows the setup the first sign-in opened.
    @ObservationIgnored private var seerrOfferPending = false
    private(set) var serverName: String?
    private(set) var userName: String?
    /// In the order they were added.
    private(set) var accounts: [StoredAccount] = []
    private(set) var activeAccount: StoredAccount? {
        didSet { synchronizeAccountContext() }
    }
    /// Retained identity for reauthentication. It has no active credential.
    private(set) var reauthenticationAccount: StoredAccount?
    var isAddingAccount = false
    let client: JellyfinClient
    let seerr: SeerrSessionStore
    /// Owned here because a SyncPlay group belongs to the account that joined it.
    let syncPlay = SyncPlayStore()
    let recentSearches: RecentSearchStore
    /// The viewer's track and subtitle choices. One store of each for the
    /// whole app: a screen with its own would save over what another wrote.
    let trackPreferences: TrackPreferencesStore
    let subtitlePreferences: SubtitlePreferencesStore
    var cleanupErrorMessage: String?

    private let defaults: UserDefaults
    private let isAccountDraft: Bool
    private let sessionConfiguration: URLSessionConfiguration
    private let localData: AccountLocalData
    private let credentials: any AccountCredentialStorage
    private let publicInfo: @Sendable (URL) async throws -> ServerProbe
    private let serverHeaders: ServerHeaderStore
    private let stores: AccountScopedStores
    private var draftCancelled = false
    private var pendingAuthentication: AuthenticationResult?
    private var connectionGeneration = 0
    /// The latest profile read, kept so tests can wait for it to settle.
    @ObservationIgnored private(set) var profileRefresh: Task<Void, Never>?

    #if DEBUG
    private static var didResetStateForRegression = false
    #endif

    private enum DefaultsKey {
        /// The server being connected to now. The accounts list gains an
        /// entry only once credentials work.
        static let serverURL = "server.url"
        static let serverName = "server.name"
        static let accounts = "accounts"
        static let activeAccountId = "session.activeAccountId"
        static let expiredAccounts = "session.expiredAccountIds"
        /// The pre-migration single-slot layout. Read once by the migration.
        static let legacyUserId = "session.userId"
        static let legacyUserName = "session.userName"
    }

    private enum KeychainKey {
        /// The pre-migration single-slot layout. Read once by the migration.
        static let legacyAccessToken = "accessToken"
        static let deviceId = "deviceId"
    }

    init(accountDraft: Bool = false, defaults: UserDefaults = .standard,
         sessionConfiguration: URLSessionConfiguration = .default,
         credentials: any AccountCredentialStorage = SystemAccountCredentials(),
         seerrClient: SeerrClient? = nil,
         serverHeaders: ServerHeaderStore = .shared,
         stores: AccountScopedStores = .shared,
         publicInfo: @escaping @Sendable (URL) async throws -> ServerProbe = JellyfinClient.fetchPublicInfo) {
        self.defaults = defaults
        self.serverHeaders = serverHeaders
        self.stores = stores
        self.sessionConfiguration = sessionConfiguration
        self.credentials = credentials
        self.publicInfo = publicInfo
        let localData = AccountLocalData(defaults: defaults, credentials: credentials)
        self.localData = localData
        recentSearches = RecentSearchStore(defaults: defaults)
        trackPreferences = TrackPreferencesStore(defaults: defaults)
        subtitlePreferences = SubtitlePreferencesStore(defaults: defaults)
        seerr = SeerrSessionStore(
            client: seerrClient ?? SeerrClient(), defaults: defaults, localData: localData, serverHeaders: serverHeaders
        )
        isAccountDraft = accountDraft
        let deviceId: String
        if let stored = credentials.string(for: KeychainKey.deviceId) {
            deviceId = stored
        } else {
            deviceId = UUID().uuidString
            try? credentials.set(deviceId, for: KeychainKey.deviceId)
        }
        client = JellyfinClient(deviceId: deviceId, sessionConfiguration: sessionConfiguration)
        client.onSessionExpired = { [weak self] identity in self?.sessionExpired(identity) }
        seerr.releaseServerHeaders = { [weak self] server in self?.releaseServerHeaders(forServers: [server]) }
        if !accountDraft {
            #if DEBUG
            // Regression lane: clear what an earlier run left before restore()
            // re-activates it. Once per process, so the account-draft store skips it.
            if RegressionStateReset.isRequested(), !Self.didResetStateForRegression {
                Self.didResetStateForRegression = true
                let removed = RegressionStateReset.run(defaults: defaults, credentials: credentials)
                stores.topShelf?.clear()
                print("RegressionStateReset: removed \(removed.defaultsKeys.count) defaults keys and \(removed.credentialNames.count) credentials")
            }
            #endif
            retryCredentialCleanup()
            restore()
            // Sweep state left by the retired direct OpenSubtitles integration.
            RetiredSubtitleProviderCleanup.run(
                defaults: defaults,
                credentials: credentials,
                cachesDirectory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            )
            if activeAccount == nil { synchronizeAccountContext() }
        }
    }

    private func synchronizeAccountContext() {
        guard !isAccountDraft else { return }
        recentSearches.configure(accountID: activeAccount?.id)
        trackPreferences.configure(accountID: activeAccount?.id)
        subtitlePreferences.configure(accountID: activeAccount?.id)
        // Include the re-authenticating account so its sign-in screen keeps its theme.
        stores.themes.configure(accountID: (activeAccount ?? reauthenticationAccount)?.id, owner: ObjectIdentifier(self))
        stores.topShelf?.activate(accountID: activeAccount?.id)
        seerr.select(activeAccount)
        // Leaves the previous account's group, socket and clock.
        syncPlay.configure(client: client, accountID: activeAccount?.id)
        #if os(iOS)
        stores.downloads.activate(accountID: activeAccount?.id, owner: ObjectIdentifier(self))
        if activeAccount != nil {
            Task { await stores.downloads.refreshPermission(client: client) }
        }
        #endif
    }

    func retryCredentialCleanup() {
        do {
            try localData.retryPendingRemovals()
            cleanupErrorMessage = nil
        } catch { reportCleanupFailure() }
    }

    private func reportCleanupFailure() {
        cleanupErrorMessage = "The account's local access has been removed, but some saved credentials could not be deleted. Retry cleanup before adding that account again."
    }

    private func restore() {
        migrateLegacySessionIfNeeded()
        accounts = loadAccounts()

        // Resume the last account. The picker is in Settings.
        if let id = defaults.string(forKey: DefaultsKey.activeAccountId),
           let account = accounts.first(where: { $0.id == id }) {
            if !activate(account) { beginReauthentication(account) }
            return
        }

        if !accounts.isEmpty {
            phase = .choosingAccount
            return
        }

        // No accounts: resume an interrupted sign-in.
        guard let urlString = defaults.string(forKey: DefaultsKey.serverURL),
              let url = URL(string: urlString) else {
            phase = .welcome
            return
        }
        client.configure(serverURL: url)
        serverName = defaults.string(forKey: DefaultsKey.serverName)
        phase = .needsSignIn
    }

    // MARK: - Accounts

    /// Fails only when the token is gone or rejected. Never probes the
    /// server, so offline startup keeps remembered sessions usable.
    @discardableResult
    private func activate(_ account: StoredAccount) -> Bool {
        guard !expiredAccountIDs.contains(account.id),
              !localData.pendingAccountIDs.contains(account.id),
              let token = credentials.string(for: account.keychainAccount) else { return false }
        var account = account
        account.lastUsedAt = Date.now.timeIntervalSince1970
        save(accounts: accounts.map { $0.id == account.id ? account : $0 })
        client.configure(serverURL: account.serverURL)
        client.activateSession(token: token, userId: account.userId)
        activeAccount = account
        reauthenticationAccount = nil
        serverName = account.serverName
        userName = account.userName
        defaults.set(account.id, forKey: DefaultsKey.activeAccountId)
        phase = .signedIn
        refreshProfile(of: account)
        Task { [client] in await client.refreshServerVersion() }
        return true
    }

    /// Catches up a changed name or picture after activation. An unreachable
    /// server keeps the stored record. A switch or sign-out mid-read discards it.
    private func refreshProfile(of account: StoredAccount) {
        let generation = connectionGeneration
        profileRefresh = Task { [weak self] in
            guard let self, let user = try? await client.currentUser() else { return }
            guard connectionGeneration == generation,
                  phase == .signedIn,
                  activeAccount?.id == account.id,
                  let updated = Self.refreshedProfile(of: account, from: user) else { return }
            save(accounts: accounts.map { $0.id == updated.id ? updated : $0 })
            activeAccount = updated
            userName = updated.userName
        }
    }

    /// The record a fetched profile replaces `account` with: nil when the
    /// reply is for another user or changes neither name nor picture.
    nonisolated static func refreshedProfile(of account: StoredAccount, from user: UserDto) -> StoredAccount? {
        guard user.id == account.userId else { return nil }
        let name = user.name ?? account.userName
        guard user.primaryImageTag != account.primaryImageTag || name != account.userName else { return nil }
        return StoredAccount(
            serverURL: account.serverURL,
            serverName: account.serverName,
            userId: account.userId,
            userName: name,
            primaryImageTag: user.primaryImageTag,
            lastUsedAt: account.lastUsedAt
        )
    }

    /// What a profile is in the middle of, for the picker. nil when its
    /// sign-in is gone, pending or expired. Never starts a re-sign-in.
    func latestResume(for account: StoredAccount) async -> MediaItem? {
        guard !expiredAccountIDs.contains(account.id),
              !localData.pendingAccountIDs.contains(account.id),
              let token = credentials.string(for: account.keychainAccount) else { return nil }
        return await client.peekResume(serverURL: account.serverURL, userId: account.userId, token: token)
    }

    /// Every Jellyfin call is user-scoped, so the rest follows on its own.
    func switchTo(_ account: StoredAccount) {
        connectionGeneration += 1
        // Otherwise the shelf shows the outgoing user's viewing until Home refreshes.
        stores.topShelf?.clear()
        client.clearSession()
        guard !activate(account) else { return }
        beginReauthentication(account)
    }

    func showAccountPicker() {
        connectionGeneration += 1
        client.clearSession()
        activeAccount = nil
        reauthenticationAccount = nil
        userName = nil
        phase = .choosingAccount
    }

    private var expiredAccountIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: DefaultsKey.expiredAccounts) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: DefaultsKey.expiredAccounts) }
    }

    private func sessionExpired(_ identity: JellyfinClient.SessionIdentity) {
        guard !isAccountDraft, let account = activeAccount,
              account.serverURL == identity.serverURL, account.userId == identity.userId else { return }
        // Persist rejection before Keychain deletion, so a Keychain failure
        // cannot reactivate this token next launch.
        expiredAccountIDs.insert(account.id)
        try? credentials.delete(account.keychainAccount)
        stores.topShelf?.clear()
        isAddingAccount = false
        beginReauthentication(account)
    }

    private func beginReauthentication(_ account: StoredAccount) {
        connectionGeneration += 1
        client.clearSession()
        client.configure(serverURL: account.serverURL)
        activeAccount = nil
        reauthenticationAccount = account
        serverName = account.serverName
        userName = account.userName
        defaults.set(account.id, forKey: DefaultsKey.activeAccountId)
        defaults.set(account.serverURL.absoluteString, forKey: DefaultsKey.serverURL)
        defaults.set(account.serverName, forKey: DefaultsKey.serverName)
        phase = .needsSignIn
    }

    func addAccount() {
        isAddingAccount = true
    }

    /// Reuses the active server's address and name, never its user or credentials.
    func makeAccountDraft() -> SessionStore {
        let draft = SessionStore(
            accountDraft: true, defaults: defaults, sessionConfiguration: sessionConfiguration,
            credentials: credentials, serverHeaders: serverHeaders, stores: stores, publicInfo: publicInfo
        )
        if let account = activeAccount {
            draft.client.configure(serverURL: account.serverURL)
            draft.serverName = account.serverName
            draft.phase = .needsSignIn
        }
        return draft
    }

    /// Setup uses a separate client and persists nothing until the parent
    /// accepts a sign-in, so cancel leaves the active account untouched.
    func cancelAccountDraft() {
        guard isAccountDraft else { return }
        draftCancelled = true
        connectionGeneration += 1
        pendingAuthentication = nil
        // Headers staged for a server that never gained an account.
        releaseServerHeaders(forServers: [client.serverURL])
        client.clearSession()
    }

    func finishAddingAccount(from draft: SessionStore) throws {
        guard draft.isAccountDraft, !draft.draftCancelled,
              let account = draft.activeAccount,
              let result = draft.pendingAuthentication else { throw CancellationError() }
        try persistSignIn(result, account: account)
        switchTo(account)
        isAddingAccount = false
    }

    private func checkConnection(_ generation: Int) throws {
        try Task.checkCancellation()
        guard !draftCancelled, generation == connectionGeneration else { throw CancellationError() }
    }

    #if os(iOS)
    /// The downloads on this device that `remove` deletes with the account.
    func downloadCount(for account: StoredAccount) -> Int {
        stores.downloads.downloadCount(forAccountKey: DownloadStore.accountKey(for: account.id))
    }
    #endif

    /// The account Change Server forgets: the one signing in again, never a
    /// draft's.
    var accountForgottenByChangingServer: StoredAccount? {
        isAccountDraft ? nil : activeAccount ?? reauthenticationAccount
    }

    func remove(_ account: StoredAccount) throws {
        localData.beginRemoval(accountID: account.id)
        #if os(iOS)
        stores.downloads.removeAll(forAccountKey: DownloadStore.accountKey(for: account.id))
        #endif
        expiredAccountIDs.remove(account.id)
        let removedActiveAccount = activeAccount?.id == account.id || reauthenticationAccount?.id == account.id
        let seerrServer = Self.seerrServer(for: account, defaults: defaults)
        save(accounts: accounts.filter { $0.id != account.id })
        if !accounts.contains(where: { $0.serverURL == account.serverURL }) {
            defaults.removeObject(forKey: AccountLocalData.seerrServerKey(account))
        }
        releaseServerHeaders(forServers: [account.serverURL, seerrServer])
        if removedActiveAccount {
            connectionGeneration += 1
            stores.topShelf?.clear()
            client.clearSession()
            activeAccount = nil
            reauthenticationAccount = nil
            serverName = nil
            userName = nil
            defaults.removeObject(forKey: DefaultsKey.activeAccountId)
            defaults.removeObject(forKey: DefaultsKey.serverURL)
            defaults.removeObject(forKey: DefaultsKey.serverName)
        }
        if accounts.isEmpty {
            stores.topShelf?.clear()
            client.clearSession()
            phase = .needsServer
        } else if removedActiveAccount {
            phase = .choosingAccount
        }
        do {
            try localData.finishRemoval(accountID: account.id)
            if localData.pendingAccountIDs.isEmpty { cleanupErrorMessage = nil }
        } catch {
            reportCleanupFailure()
            throw error
        }
    }

    /// Lets the tab bar draw at launch. Keyed by account so a switch never
    /// flashes the previous account's libraries.
    func cachedLibraries() -> [LibraryTab] {
        guard let key = libraryCacheKey, let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([LibraryTab].self, from: data)) ?? []
    }

    func cacheLibraries(_ libraries: [LibraryTab]) {
        guard let key = libraryCacheKey else { return }
        defaults.set(try? JSONEncoder().encode(libraries), forKey: key)
    }

    /// The cached library list's defaults key before the account id.
    /// `AccountLocalData` lists it, so the cache goes when the account does.
    nonisolated static let libraryCacheKeyPrefix = "libraries."

    private var libraryCacheKey: String? {
        activeAccount.map { Self.libraryCacheKeyPrefix + $0.id }
    }

    private func loadAccounts() -> [StoredAccount] {
        guard let data = defaults.data(forKey: DefaultsKey.accounts) else { return [] }
        return (try? JSONDecoder().decode([StoredAccount].self, from: data)) ?? []
    }

    /// A proxy's headers go once no account's server, and no Seerr saved for
    /// one, is the server they were for. With nothing left on the host at all,
    /// every scope goes, staged ones included. Read from storage, not
    /// `accounts`, because an account draft holds none.
    func releaseServerHeaders(forServers servers: [URL?]) {
        let inUse = Self.serversInUse(accounts: loadAccounts(), defaults: defaults)
        for server in servers.compactMap({ $0 }) {
            guard let host = server.host()?.lowercased() else { continue }
            let onHost = inUse.filter { $0.host()?.lowercased() == host }
            if onHost.isEmpty {
                serverHeaders.removeHeaders(forHost: host)
            } else if !onHost.contains(where: { ServerHeaderStore.scope(for: $0) == ServerHeaderStore.scope(for: server) }) {
                serverHeaders.removeHeaders(forServer: server)
            }
        }
    }

    static func serversInUse(accounts: [StoredAccount], defaults: UserDefaults) -> [URL] {
        accounts.flatMap { [$0.serverURL, seerrServer(for: $0, defaults: defaults)].compactMap { $0 } }
    }

    private static func seerrServer(for account: StoredAccount, defaults: UserDefaults) -> URL? {
        defaults.string(forKey: AccountLocalData.seerrServerKey(account)).flatMap(URL.init(string:))
    }

    private func save(accounts list: [StoredAccount]) {
        accounts = list
        defaults.set(try? JSONEncoder().encode(list), forKey: DefaultsKey.accounts)
    }

    /// One-time move off the single-slot layout. Without it an upgrade signs everyone out.
    private func migrateLegacySessionIfNeeded() {
        guard defaults.data(forKey: DefaultsKey.accounts) == nil,
              let urlString = defaults.string(forKey: DefaultsKey.serverURL),
              let url = URL(string: urlString),
              let userId = defaults.string(forKey: DefaultsKey.legacyUserId),
              let token = credentials.string(for: KeychainKey.legacyAccessToken) else { return }

        let account = StoredAccount(
            serverURL: url,
            serverName: defaults.string(forKey: DefaultsKey.serverName),
            userId: userId,
            userName: defaults.string(forKey: DefaultsKey.legacyUserName)
        )
        do {
            try credentials.set(token, for: account.keychainAccount)
            guard credentials.string(for: account.keychainAccount) == token else {
                throw KeychainStore.StoreError.verificationFailed
            }
        } catch {
            // Keep the old slot. A failed migration must not sign out.
            return
        }
        save(accounts: [account])
        defaults.set(account.id, forKey: DefaultsKey.activeAccountId)

        try? credentials.delete(KeychainKey.legacyAccessToken)
        defaults.removeObject(forKey: DefaultsKey.legacyUserId)
        defaults.removeObject(forKey: DefaultsKey.legacyUserName)
    }

    // MARK: - First run

    func finishWelcome() {
        guard phase == .welcome else { return }
        phase = .needsServer
    }

    /// Leaves the setup, finished or skipped, for the Seerr offer or Home.
    func finishSetup() {
        guard phase == .settingUp else { return }
        phase = seerrOfferPending ? .offeringSeerr : .signedIn
        seerrOfferPending = false
    }

    func finishSeerrOffer() {
        guard phase == .offeringSeerr else { return }
        phase = .signedIn
    }

    // MARK: - Connect

    func connect(to input: String) async throws {
        connectionGeneration += 1
        let generation = connectionGeneration
        try checkConnection(generation)
        let candidates = Self.candidateURLs(for: input)
        guard !candidates.isEmpty else { throw ServerAddress.Failure.invalid }
        var lastError: Error = JellyfinError.invalidServerURL
        for url in candidates {
            do {
                let probe = try await publicInfo(url)
                try checkConnection(generation)
                let url = probe.baseURL
                client.configure(serverURL: url)
                client.setServerVersion(probe.info.version)
                serverHeaders.narrow(toServer: url)
                serverName = probe.info.serverName
                if !isAccountDraft {
                    defaults.set(url.absoluteString, forKey: DefaultsKey.serverURL)
                    defaults.set(probe.info.serverName, forKey: DefaultsKey.serverName)
                }
                phase = .needsSignIn
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch LocalNetworkAccess.Failure.denied {
                try checkConnection(generation)
                throw LocalNetworkAccess.Failure.denied
            } catch {
                try checkConnection(generation)
                lastError = error
            }
        }
        throw lastError
    }

    /// Schemeless input tries https and http, plus port 8096 when none is
    /// given. LAN-looking hosts try http first so https can't stall them.
    nonisolated static func candidateURLs(for input: String) -> [URL] {
        ServerAddress.candidateURLs(for: input, service: .jellyfin)
    }

    // MARK: - Sign-in

    func signIn(username: String, password: String) async throws {
        let generation = connectionGeneration
        try checkConnection(generation)
        let result = try await client.authenticateByName(username: username, password: password)
        try checkConnection(generation)
        try completeSignIn(with: result)
    }

    #if DEBUG
    /// Lets the UI regression suite run on a clean simulator, against the
    /// public demo or a fixture server from the launch environment. Not in Release.
    func bootstrapPublicDemoForRegressionIfRequested() async {
        // Not gated on `phase`: the lane must replace whatever account
        // restore() activated. Nothing here persists.
        guard UserDefaults.standard.bool(forKey: "debug.playerRegression"),
              UserDefaults.standard.bool(forKey: "debug.regressionBootstrapPublicDemo") else { return }
        let environment = ProcessInfo.processInfo.environment
        let address = environment["LAGOON_REGRESSION_SERVER"]
            ?? "https://demo.jellyfin.org/stable"
        let username = environment["LAGOON_REGRESSION_USER"] ?? "demo"
        let password = environment["LAGOON_REGRESSION_PASS"] ?? ""
        do {
            try await connect(to: address)
            let result = try await client.authenticateByName(username: username, password: password)
            guard let url = client.serverURL else { return }
            if UserDefaults.standard.bool(forKey: "debug.accountPrivacyRegression"), url.host == "127.0.0.1" {
                // Fixture only: persist normally so tests drive the real picker.
                try completeSignIn(with: result)
                finishSetup()
                finishSeerrOffer()
                if let term = environment["LAGOON_REGRESSION_SEARCH"] { recentSearches.record(term) }
                return
            }
            // Activate directly so the harness needs no keychain or stored accounts.
            let account = StoredAccount(
                serverURL: url,
                serverName: serverName,
                userId: result.user.id,
                userName: result.user.name,
                primaryImageTag: result.user.primaryImageTag
            )
            client.activateSession(token: result.accessToken, userId: result.user.id)
            activeAccount = account
            userName = result.user.name
            // The setup follows a first sign-in the harness never makes.
            phase = UserDefaults.standard.bool(forKey: "debug.setupAtLaunch") ? .settingUp : .signedIn
        } catch {
            print("RegressionBootstrap failed: \(error.localizedDescription)")
        }
    }
    #endif

    func quickConnectAvailable() async -> Bool {
        (try? await client.quickConnectEnabled()) ?? false
    }

    func startQuickConnect() async throws -> QuickConnectResult {
        try await client.initiateQuickConnect()
    }

    /// One poll step, true once the code is approved and the session is active.
    func pollQuickConnect(secret: String) async throws -> Bool {
        let generation = connectionGeneration
        try checkConnection(generation)
        let state = try await client.quickConnectState(secret: secret)
        try checkConnection(generation)
        guard state.authenticated else { return false }
        let result = try await client.authenticateWithQuickConnect(secret: secret)
        try checkConnection(generation)
        try completeSignIn(with: result)
        return true
    }

    private func completeSignIn(with result: AuthenticationResult) throws {
        guard let url = client.serverURL else { return }
        let account = StoredAccount(
            serverURL: url,
            serverName: serverName,
            userId: result.user.id,
            userName: result.user.name,
            primaryImageTag: result.user.primaryImageTag
        )
        // Only the install's first account. Adding one later, or signing in
        // again, goes straight to Home. Seerr is offered after the setup,
        // unless the server already has it.
        let isFirstSignIn = !isAccountDraft && reauthenticationAccount == nil && accounts.isEmpty
        seerrOfferPending = isFirstSignIn && !seerr.hasSavedServer(for: account)
        if isAccountDraft {
            pendingAuthentication = result
        } else {
            try persistSignIn(result, account: account)
        }

        // Sign-in carries the policy, saving a Users/Me round trip.
        client.activateSession(
            token: result.accessToken,
            userId: result.user.id,
            policy: result.user.policy
        )
        activeAccount = account
        reauthenticationAccount = nil
        userName = result.user.name
        phase = isFirstSignIn ? .settingUp : .signedIn
    }

    private func persistSignIn(_ result: AuthenticationResult, account: StoredAccount) throws {
        // Re-adding must not resurrect cookies left by a failed local forget.
        try localData.finishRemoval(accountID: account.id)
        try credentials.set(result.accessToken, for: account.keychainAccount)
        guard credentials.string(for: account.keychainAccount) == result.accessToken else {
            throw KeychainStore.StoreError.verificationFailed
        }
        expiredAccountIDs.remove(account.id)
        save(accounts: loadAccounts().filter { $0.id != account.id } + [account])
        defaults.set(account.id, forKey: DefaultsKey.activeAccountId)
        defaults.set(account.serverURL.absoluteString, forKey: DefaultsKey.serverURL)
        defaults.set(account.serverName, forKey: DefaultsKey.serverName)
    }

    // MARK: - Sign-out

    /// Forgets the active account, since its token is revoked. Other
    /// accounts survive and the picker takes over.
    func signOut() async {
        connectionGeneration += 1
        let account = activeAccount ?? reauthenticationAccount
        let remote = client.sessionSnapshot()
        let linkedRemote = seerr.client.sessionSnapshot()
        // Clean up locally before suspending the network, so offline logout
        // drops access at once.
        if let account { try? remove(account) }
        client.clearSession()
        activeAccount = nil
        reauthenticationAccount = nil
        userName = nil
        defaults.removeObject(forKey: DefaultsKey.activeAccountId)
        // `remove` cleared the stored server, so there is nothing to sign in to.
        phase = accounts.isEmpty ? .needsServer : .choosingAccount
        async let jellyfinLogout: Void? = try? remote.logout()
        async let seerrLogout: Void? = linkedRemote.sessionCookie == nil ? nil : try? linkedRemote.logout()
        _ = await (jellyfinLogout, seerrLogout)
    }

    func forgetServer() async {
        connectionGeneration += 1
        let server = client.serverURL
        // A re-authenticating account is never the active one. Keep it past
        // the reset or it stays in the picker with no way to remove it.
        let forgotten = accountForgottenByChangingServer
        reauthenticationAccount = nil
        if isAccountDraft {
            client.clearSession()
            activeAccount = nil
            pendingAuthentication = nil
            serverName = nil
            userName = nil
            phase = .needsServer
            releaseServerHeaders(forServers: [server])
            return
        }
        // Invalidate now. After revocation, leave any later account alone.
        let remote = client.sessionSnapshot()
        let linkedRemote = seerr.client.sessionSnapshot()
        if let forgotten { try? remove(forgotten) }
        client.clearSession()
        activeAccount = nil
        defaults.removeObject(forKey: DefaultsKey.activeAccountId)
        defaults.removeObject(forKey: DefaultsKey.serverURL)
        defaults.removeObject(forKey: DefaultsKey.serverName)
        serverName = nil
        phase = .needsServer
        // A server left before its first sign-in has no account to take them.
        releaseServerHeaders(forServers: [server])
        async let jellyfinLogout: Void? = try? remote.logout()
        async let seerrLogout: Void? = linkedRemote.sessionCookie == nil ? nil : try? linkedRemote.logout()
        _ = await (jellyfinLogout, seerrLogout)
    }
}
