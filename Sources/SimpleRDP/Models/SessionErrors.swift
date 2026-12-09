import Foundation
import RDPKit

public struct SessionEndSummary: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case cancelled
        case credentialsRequired
        case failed
        case ended
    }

    public var kind: Kind
    public var title: String
    public var message: String
    public var offersCredentialsRetry: Bool

    public init(
        kind: Kind,
        title: String,
        message: String,
        offersCredentialsRetry: Bool = false
    ) {
        self.kind = kind
        self.title = title
        self.message = message
        self.offersCredentialsRetry = offersCredentialsRetry
    }

    public static let cancelled = SessionEndSummary(
        kind: .cancelled,
        title: String(localized: "Disconnected"),
        message: String(localized: "You disconnected from the remote session.")
    )

    public init(report: RDPConnectionReport, showedDesktop: Bool) {
        let termination = report.remoteTermination
        if let failure = report.failure {
            let redirectedTo = report.redirectionDepth > 0 ? report.target : nil
            self = Self.fromFailure(failure, error: report.error, redirectedTo: redirectedTo)
            return
        }
        if report.status == "failure" || report.error != nil {
            self = SessionEndSummary(
                kind: .failed,
                title: String(localized: "Connection Failed"),
                message: report.error ?? String(localized: "The connection failed at \(report.stage).")
            )
            return
        }
        if showedDesktop {
            self = SessionEndSummary(
                kind: .ended,
                title: String(localized: "Session Ended"),
                message: termination.map(Self.message(for:)) ?? String(localized: "The server closed the connection.")
            )
            return
        }
        let preDesktopMessage = if let termination {
            String(localized: "\(Self.message(for: termination)) This happened before the desktop appeared.")
        } else {
            String(localized: "The session ended before the desktop appeared.")
        }
        self = SessionEndSummary(
            kind: .ended,
            title: String(localized: "Session Ended"),
            message: preDesktopMessage
        )
    }

    private static func fromFailure(
        _ failure: RDPConnectionFailure,
        error: String?,
        redirectedTo: String?
    ) -> SessionEndSummary {
        if failure == .cancelled {
            return .cancelled
        }
        let (text, offersRetry) = failureDetails(failure, error: error, redirectedTo: redirectedTo)
        switch failure {
        case .credentialsRequired, .negotiation(code: .hybridRequiredByServer):
            return SessionEndSummary(
                kind: .credentialsRequired,
                title: String(localized: "Sign In Required"),
                message: text,
                offersCredentialsRetry: offersRetry
            )
        default:
            return SessionEndSummary(
                kind: .failed,
                title: String(localized: "Connection Failed"),
                message: text,
                offersCredentialsRetry: offersRetry
            )
        }
    }

    private static func failureDetails(
        _ failure: RDPConnectionFailure,
        error: String?,
        redirectedTo: String?
    ) -> (String, Bool) {
        if let transport = transportFailureDetails(failure, redirectedTo: redirectedTo) {
            return transport
        }
        switch failure {
        case .negotiation(code: .hybridRequiredByServer), .credentialsRequired:
            return (
                String(localized: "This server requires you to sign in before connecting. Enter your username and password."),
                true
            )
        case .negotiation(code: .sslWithUserAuthRequiredByServer):
            return (String(localized: "The server requires a client certificate, which \(AppInfo.name) doesn't support."), false)
        case .negotiation(code: .sslNotAllowedByServer), .unsupportedSecurityProtocol:
            return (String(localized: "This server uses legacy RDP security without TLS encryption, which \(AppInfo.name) doesn't support."), false)
        case .negotiation(code: .sslCertificateNotOnServer):
            return (String(localized: "The server did not provide a TLS certificate."), false)
        case .negotiation:
            return (String(localized: "The server refused the security protocols offered."), false)
        case .legacyCredSSPVersion:
            // swiftlint:disable:next line_length
            return (String(localized: "The server uses an older authentication protocol with a security vulnerability, which requires confirmation."), false)
        case let .credSSP(status):
            return message(for: status)
        case .credSSPClosedAfterCredentials:
            return (String(localized: "The server closed the connection after sign-in. Verify your username and password."), true)
        case .earlyUserAuthorizationDenied:
            return (String(localized: "Access was denied for this account."), false)
        case .rdSTLS:
            return (String(localized: "The redirected server refused sign-in."), false)
        case .licensing:
            return (String(localized: "The server could not issue a Remote Desktop license for this connection."), false)
        case let .serverTermination(termination):
            return (message(for: termination), termination.category == .freshCredentialsRequired)
        case .invalidConfiguration:
            return (String(localized: "Check that your username, domain, and password are valid and not too long."), true)
        case .clientFailure:
            return (error ?? String(localized: "An internal client error occurred."), false)
        case .graphicsFrameHandler:
            return (String(localized: "Could not render the remote desktop."), false)
        case let .noFramePresented(framesReceived, _):
            return framesReceived == 0
                ? (String(localized: "The server didn't send a desktop image in time."), false)
                : (String(localized: "Could not display the remote desktop in time."), false)
        default:
            return (String(localized: "Could not connect to the server."), false)
        }
    }

    private static func transportFailureDetails(
        _ failure: RDPConnectionFailure,
        redirectedTo: String?
    ) -> (String, Bool)? {
        switch failure {
        case .addressResolution where redirectedTo != nil:
            (String(localized: "The server redirected your session to \(redirectedTo ?? ""), which could not be resolved."), false)
        case .addressResolution:
            (String(localized: "Could not resolve the server hostname. Check the host address and your network connection."), false)
        case .connect where redirectedTo != nil:
            (String(localized: "The server redirected your session to \(redirectedTo ?? ""), which could not be reached."), false)
        case let .connect(socketError):
            (message(for: socketError), false)
        case .noConnectionConfirm(reason: .unexpectedReply):
            (String(localized: "The server did not reply as a Remote Desktop server. Check the hostname and port."), false)
        case .noConnectionConfirm:
            // swiftlint:disable:next line_length
            (String(localized: "The server stopped responding while connecting. It may be at its session limit or blocked by a firewall."), false)
        case .tls:
            (String(localized: "Could not establish a secure (TLS) connection to the server."), false)
        case .tlsKeyUsageIncorrect:
            (String(localized: "The server's certificate does not allow the required TLS key exchange."), false)
        case .connectionLost:
            (String(localized: "The connection to the server was lost."), false)
        case .connectionClosed:
            (String(localized: "The server closed the connection."), false)
        case .timedOut:
            (String(localized: "The connection timed out waiting for the server."), false)
        case .cancelled:
            (SessionEndSummary.cancelled.message, false)
        case .protocolViolation:
            (String(localized: "The server sent an unexpected response and the connection was closed."), false)
        default:
            nil
        }
    }

    private static func message(for error: RDPSocketError) -> String {
        switch error.category {
        case .refused:
            String(localized: "Connection refused. Verify that Remote Desktop is enabled on the server and the port is correct.")
        case .hostUnreachable:
            // swiftlint:disable:next line_length
            String(localized: "The server is unreachable. If it is on your local network, allow Local Network access in System Settings › Privacy & Security › Local Network.")
        case .networkUnreachable:
            String(localized: "No network route to the server. Check your Wi-Fi, Ethernet, or VPN connection.")
        case .timedOut:
            String(localized: "Timed out connecting to the server. Check the hostname, port, and firewall rules.")
        case .notPermitted:
            String(localized: "macOS blocked the connection (local firewall or network filter).")
        case .other:
            String(localized: "Could not connect to the server.")
        }
    }

    private static func message(for status: RDPLogonStatus) -> (String, Bool) {
        switch status {
        case .logonFailure, .wrongPassword, .noSuchUser:
            (String(localized: "Incorrect username or password."), true)
        case .accountLockedOut:
            (String(localized: "This account is locked out. Try again later or contact an administrator."), false)
        case .accountDisabled:
            (String(localized: "This account is disabled."), false)
        case .accountExpired:
            (String(localized: "This account has expired."), false)
        case .passwordExpired:
            (String(localized: "Your password has expired and must be changed before signing in."), false)
        case .passwordMustChange:
            (String(localized: "Your password must be changed before signing in."), false)
        case .logonTypeNotGranted:
            (String(localized: "This account is not permitted to sign in remotely."), false)
        case .accountRestriction:
            (String(localized: "Account restrictions prevent remote sign-in. Blank passwords are often blocked by the server."), false)
        case .invalidLogonHours:
            (String(localized: "Sign-in is not allowed at this time."), false)
        case .invalidWorkstation:
            (String(localized: "Sign-in is not allowed from this computer."), false)
        default:
            (String(localized: "Sign-in was refused by the server."), true)
        }
    }

    private static func message(for termination: RDPRemoteTermination) -> String {
        switch termination.category {
        case .user:
            String(localized: "The remote session was signed out or disconnected.")
        case .admin:
            String(localized: "An administrator ended the session, or the server is restarting or shutting down.")
        case .timeLimit:
            String(localized: "The session reached the server's idle or time limit.")
        case .replaced:
            String(localized: "Another connection took over this session.")
        case .accessDenied:
            String(localized: "The server denied access for this session.")
        case .freshCredentialsRequired:
            String(localized: "The server requires you to enter your credentials again.")
        case .licensing:
            String(localized: "The server could not license this session.")
        case .serverError:
            String(localized: "The session ended due to a server error.")
        case .protocolError:
            String(localized: "The session ended due to a protocol error.")
        case .unspecified, .unknown:
            String(localized: "The server ended the session.")
        }
    }
}
