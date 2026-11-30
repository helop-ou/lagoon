import Foundation
import LagoonEngine

/// Where a failed Jellyfin or Seerr request becomes a diagnostic record.
/// Expected conditions (unreachable, lost connection, 401/403) go to history
/// only. The rest are incidents grouped by client, route and code. Only the
/// method and route shape leave this function.
nonisolated enum APIDiagnostics {
    static func transportFailed(
        _ error: Error,
        request: URLRequest,
        serverURL: URL?,
        client: String,
        serverVersion: String? = nil,
        startedAt: TimeInterval,
        hub: DiagnosticsHub = Diagnostics.shared
    ) {
        if error is CancellationError { return }
        if let urlError = error as? URLError, urlError.code == .cancelled { return }
        let nsError = error as NSError
        var fields = baseFields(
            request: request, serverURL: serverURL, client: client, serverVersion: serverVersion, startedAt: startedAt
        )
        if let domain = DiagnosticSchema.token(nsError.domain) {
            fields["errorDomain"] = domain
        }
        fields["errorCode"] = .int(nsError.code)
        hub.record(.apiFailure, fields)
        guard !DiagnosticNetworkClassifier.isExpectedTransportFailure(error) else { return }
        let route = routeToken(fields["route"])
        hub.report(
            .apiRequestFailed,
            level: .warning,
            variant: [client, route, nsError.domain, String(nsError.code)],
            fields: fields
        )
    }

    static func statusFailed(
        _ status: Int,
        request: URLRequest,
        serverURL: URL?,
        client: String,
        serverVersion: String? = nil,
        startedAt: TimeInterval,
        hub: DiagnosticsHub = Diagnostics.shared
    ) {
        var fields = baseFields(
            request: request, serverURL: serverURL, client: client, serverVersion: serverVersion, startedAt: startedAt
        )
        fields["httpStatus"] = .int(status)
        if status == 401 {
            hub.record(.apiSessionExpired, fields)
            return
        }
        hub.record(.apiFailure, fields)
        guard !DiagnosticNetworkClassifier.isExpectedStatus(status) else { return }
        let route = routeToken(fields["route"])
        hub.report(
            .apiRequestFailed,
            level: status >= 500 ? .warning : .error,
            variant: [client, route, "status\(status)"],
            fields: fields
        )
    }

    /// A 2xx body the app could not decode: the contract drifted or a DTO
    /// is wrong. The coding key names a Jellyfin field, never a value.
    static func decodeFailed(
        _ error: Error,
        request: URLRequest,
        serverURL: URL?,
        client: String,
        serverVersion: String? = nil,
        hub: DiagnosticsHub = Diagnostics.shared
    ) {
        var fields = baseFields(
            request: request, serverURL: serverURL, client: client, serverVersion: serverVersion, startedAt: nil
        )
        var kind = "unknown"
        var key: String?
        if let decoding = error as? DecodingError {
            switch decoding {
            case .keyNotFound(let codingKey, _):
                kind = "keyNotFound"
                key = codingKey.stringValue
            case .typeMismatch(_, let context):
                kind = "typeMismatch"
                key = context.codingPath.last?.stringValue
            case .valueNotFound(_, let context):
                kind = "valueNotFound"
                key = context.codingPath.last?.stringValue
            case .dataCorrupted(let context):
                kind = "dataCorrupted"
                key = context.codingPath.last?.stringValue
            @unknown default:
                kind = "unknown"
            }
        }
        fields["errorDomain"] = .string("DecodingError.\(kind)")
        if let key = DiagnosticSchema.token(key) {
            fields["decodingKey"] = key
        }
        hub.record(.apiFailure, fields)
        let route = routeToken(fields["route"])
        hub.report(
            .apiDecodeFailed,
            level: .error,
            variant: [client, route, kind, key ?? ""],
            fields: fields
        )
    }

    private static func baseFields(
        request: URLRequest,
        serverURL: URL?,
        client: String,
        serverVersion: String?,
        startedAt: TimeInterval?
    ) -> [String: DiagnosticValue] {
        var fields: [String: DiagnosticValue] = ["client": .string(client)]
        // As the server gave it: one that does not read as a version is
        // dropped by the schema and counted, which is worth knowing too.
        if let serverVersion {
            fields["serverVersion"] = .string(serverVersion)
        }
        if let method = request.httpMethod, DiagnosticSchema.httpMethodChoices.contains(method) {
            fields["httpMethod"] = .string(method)
        }
        if let url = request.url {
            fields["route"] = .string(DiagnosticRouteTemplate.template(url: url, serverURL: serverURL))
        }
        if let startedAt {
            let elapsed = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
            fields["elapsedMs"] = .double(max(elapsed, 0).rounded())
        }
        return fields
    }

    /// The route as a fingerprint token: `Users_id_Items_id_PlaybackInfo`.
    /// Not dotted: a token ending in a short lowercase label, like `Items.id`
    /// or `auth.me`, reads as an address and the schema drops it.
    static func routeToken(_ value: DiagnosticValue?) -> String {
        guard case .string(let route)? = value else { return "route" }
        let token = route
            .replacingOccurrences(of: "{id}", with: "id")
            .replacingOccurrences(of: "/", with: "_")
        return String(token.prefix(DiagnosticSchema.tokenMaximumLength))
    }
}
