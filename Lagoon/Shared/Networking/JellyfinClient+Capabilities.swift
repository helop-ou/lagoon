import Foundation

extension JellyfinClient {
    /// `ClientCapabilitiesDto`, with only the fields Lagoon can claim.
    nonisolated struct ClientCapabilities: Encodable {
        let playableMediaTypes: [String]
        let supportedCommands: [String]
        let supportsMediaControl: Bool
        let supportsPersistentIdentifier: Bool
    }

    /// `SupportedCommands` stays empty until the player handles
    /// `GeneralCommand`. Otherwise other clients offer controls that do
    /// nothing. SyncPlay works without this call.
    func reportCapabilities() async throws {
        try await postVoid("Sessions/Capabilities/Full", body: ClientCapabilities(
            playableMediaTypes: ["Video"],
            supportedCommands: [],
            supportsMediaControl: true,
            supportsPersistentIdentifier: true
        ))
    }
}
