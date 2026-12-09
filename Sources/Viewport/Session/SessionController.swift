import AppKit
import Foundation
import RDPKit
import RDPKitAppKit
import SystemConfiguration

/// Tracks active live sessions weakly so app quit can close them cleanly.
@MainActor
public final class RunningSessionsRegistry {
    public static let shared = RunningSessionsRegistry()

    private struct Entry {
        weak var session: RDPLiveSession?
    }

    private var entries: [Entry] = []

    public var sessions: [RDPLiveSession] {
        entries.compactMap(\.session)
    }

    public func track(_ session: RDPLiveSession) {
        entries.removeAll { $0.session == nil }
        entries.append(Entry(session: session))
    }
}

public struct CertificatePromptState: Equatable, Sendable {
    public var refusal: RDPServerCertificateRefusal
    public var host: String
    public var port: UInt16
    public var sha256: String?
}

private struct LiveSessionRunContext: Sendable {
    let target: RDPConnectionTarget
    let credentials: RDPCredentials?
    let identity: RDPConnectionIdentity
    let shouldRememberPassword: Bool
    let enteredPassword: String
    let acceptsConfiguredUntrusted: Bool
    let approvedKeys: Set<RDPServerCertificateTrustKey>
    let allowMissingOnce: Bool
    let trustStore: CertificateTrustStore
    let keychain: KeychainStore
    let audioPlayer: RDPAudioPlayer
    let cancellation: RDPConnectionCancellation
}

@MainActor
public final class SessionController: ObservableObject {
    public enum Phase: Equatable {
        case connecting
        case connected
        case certificatePrompt(CertificatePromptState)
        case legacyCredSSPPrompt(version: Int, host: String)
        case disconnected(SessionEndSummary)
    }

    @Published public private(set) var phase: Phase = .connecting
    @Published public private(set) var latestFrame: RDPFrameMetadata?
    @Published public private(set) var hasPresentedFrame = false
    @Published public private(set) var inputSession: RDPInputSession?
    @Published public private(set) var keyboard: RDPKeyboard = .unitedStates
    @Published public private(set) var clipboardEnabled: Bool
    @Published public private(set) var audioEnabled: Bool
    @Published public private(set) var useMacKeyboardLayout: Bool
    @Published public private(set) var serverCertificate: RDPServerCertificateInfo?
    @Published public private(set) var certificateTrustedByApp = false
    @Published public private(set) var certificateAcceptedUntrusted = false
    @Published public var draft: ConnectionDraft
    @Published public var retryUsername: String
    @Published public var retryPassword: String

    public let videoView = RDPRemoteDesktopVideoView()
    public lazy var framePresenter: RDPFramePresenter = {
        let presenter = RDPFramePresenter(videoView: videoView)
        presenter.onShow = { [weak self] presentation in
            self?.handleFrameShown(presentation)
        }
        return presenter
    }()

    public var onSessionStateChange: (() -> Void)?

    private let certificateTrustStore = CertificateTrustStore()
    private let keychainStore = KeychainStore()
    private let audioPlayer = RDPAudioPlayer()
    private let clipboard: RDPPasteboardClipboard
    private var legacyCredSSPConsent = RDPLegacyCredSSPConsent()

    private var activeSession: RDPLiveSession?
    private var displayControlSession: RDPDisplayControlSession?
    private var pendingResizeTask: Task<Void, Never>?
    private var clipboardPollingTask: Task<Void, Never>?
    private var lastSentDisplayRequest: RDPDisplayRequest?
    private var surfacePointSize: CGSize = .zero
    private var surfaceScaleFactor: CGFloat = 1

    private var sessionApprovedCertificateKeys: Set<RDPServerCertificateTrustKey> = []
    private var allowMissingFingerprintOnce = false
    private var didClose = false

    nonisolated public static let clipboardDownloadsDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(AppInfo.name)Clipboard", isDirectory: true)

    public init(draft: ConnectionDraft) {
        self.draft = draft
        self.clipboardEnabled = draft.clipboardEnabled
        self.audioEnabled = draft.audioEnabled
        self.useMacKeyboardLayout = draft.useMacKeyboardLayout
        self.retryUsername = draft.username
        self.retryPassword = draft.password
        self.clipboard = RDPPasteboardClipboard(
            isSharingEnabled: draft.clipboardEnabled,
            pasteboard: .general,
            downloadRoot: Self.clipboardDownloadsDirectory,
            quarantineAgentName: AppInfo.name
        )
    }

    public var isConnectingOrConnected: Bool {
        switch phase {
        case .connecting, .connected:
            true
        case .certificatePrompt, .legacyCredSSPPrompt, .disconnected:
            false
        }
    }

    public var canDisconnect: Bool {
        activeSession != nil
    }

    public var shouldShowDesktop: Bool {
        hasPresentedFrame && latestFrame != nil && isConnectingOrConnected
    }

    public func startIfNeeded() {
        guard activeSession == nil, !didClose else {
            return
        }
        connect()
    }

    public func connect() {
        guard !didClose else {
            return
        }
        cancelActiveSessionOnly()
        detachSessionChannels()
        framePresenter.clear()
        hasPresentedFrame = false
        latestFrame = nil
        serverCertificate = nil
        certificateTrustedByApp = false
        certificateAcceptedUntrusted = false
        phase = .connecting
        onSessionStateChange?()

        let target: RDPConnectionTarget
        let credentials: RDPCredentials?
        do {
            target = try RDPConnectionTarget(host: draft.host, port: draft.port)
            credentials = try RDPCredentials.validated(
                username: draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
                domain: draft.domain.trimmingCharacters(in: .whitespacesAndNewlines),
                password: draft.password
            )
        } catch {
            phase = .disconnected(SessionEndSummary(
                kind: .failed,
                title: String(localized: "Invalid Connection Settings"),
                message: String(describing: error)
            ))
            onSessionStateChange?()
            return
        }

        let currentKeyboard = RDPMacKeyboardLayout.current()
        keyboard = currentKeyboard

        let initialDesktopSize = resolveInitialDesktopSize()
        let approvedKeys = sessionApprovedCertificateKeys
        let allowMissingOnce = allowMissingFingerprintOnce
        allowMissingFingerprintOnce = false
        let acceptsUntrusted = draft.acceptUntrustedCertificates || !approvedKeys.isEmpty || allowMissingOnce

        let usesLegacyCredSSP = legacyCredSSPConsent.connect(to: target)
        let sessionConfiguration = makeSessionConfiguration(
            target: target,
            credentials: credentials,
            desktopSize: initialDesktopSize,
            acceptsUntrusted: acceptsUntrusted,
            usesLegacyCredSSP: usesLegacyCredSSP
        )

        startLiveSession(
            target: target,
            credentials: credentials,
            configuration: sessionConfiguration,
            approvedKeys: approvedKeys,
            allowMissingOnce: allowMissingOnce
        )
    }

    private func resolveInitialDesktopSize() -> RDPDesktopSize {
        if surfacePointSize.width > 0, surfacePointSize.height > 0 {
            return RDPDesktopSize(RDPDisplayRequest(pointSize: surfacePointSize, backingScaleFactor: 1))
        }
        let fallbackRequest = RDPDisplayRequest(
            width: 1280,
            height: 800,
            scaleFactors: RDPDisplayScaleFactors(backingScaleFactor: 1)
        )
        return (try? RDPDesktopSize(width: 1280, height: 800)) ?? RDPDesktopSize(fallbackRequest)
    }

    private func makeSessionConfiguration(
        target: RDPConnectionTarget,
        credentials: RDPCredentials?,
        desktopSize: RDPDesktopSize,
        acceptsUntrusted: Bool,
        usesLegacyCredSSP: Bool
    ) -> RDPConnectionConfiguration {
        let clientName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? AppInfo.name
        var configuration = RDPConnectionConfiguration(
            target: target,
            credentials: credentials,
            timeoutSeconds: 15,
            hideCertificateWarnings: acceptsUntrusted,
            graphicsFrameCaptureLimit: nil,
            desktopSize: desktopSize,
            clipboardEnabled: true,
            clipboardFetchesRemoteCopies: false,
            audioPlaybackEnabled: audioEnabled,
            graphicsCapabilityProfile: .automatic,
            legacyRSAKeyExchange: .fallback,
            legacyCredSSP: usesLegacyCredSSP,
            clientName: clientName
        )
        configuration.keyboard = keyboard
        configuration.connectAttempts = 3
        configuration.connectRetryDelay = 1
        return configuration
    }

    private func startLiveSession(
        target: RDPConnectionTarget,
        credentials: RDPCredentials?,
        configuration: RDPConnectionConfiguration,
        approvedKeys: Set<RDPServerCertificateTrustKey>,
        allowMissingOnce: Bool
    ) {
        let session = RDPLiveSession(threadName: "\(AppInfo.name) session")
        let cancellation = session.cancellation
        activeSession = session
        RunningSessionsRegistry.shared.track(session)
        framePresenter.isPacing = true
        startClipboardPolling()

        let recipient = session.recipient(self)
        let context = LiveSessionRunContext(
            target: target,
            credentials: credentials,
            identity: draft.identity,
            shouldRememberPassword: draft.rememberPassword,
            enteredPassword: draft.password,
            acceptsConfiguredUntrusted: draft.acceptUntrustedCertificates,
            approvedKeys: approvedKeys,
            allowMissingOnce: allowMissingOnce,
            trustStore: certificateTrustStore,
            keychain: keychainStore,
            audioPlayer: audioPlayer,
            cancellation: cancellation
        )

        let events = RDPLiveSession.Events(
            onFrameDecoded: { [weak self] presentation, _, _, _ in
                self?.framePresenter.present(presentation)
            },
            onFrameDecodeFailed: { _, _ in },
            onWireReceive: nil,
            onServerLayout: nil,
            onEnd: { nextReport in
                recipient.deliver { controller in
                    controller.handleSessionEnded(report: nextReport, target: target)
                }
            }
        )

        session.start(events: events) { run in
            Self.runClient(configuration: configuration, run: run, recipient: recipient, context: context)
        }
    }

    private nonisolated static func runClient(
        configuration: RDPConnectionConfiguration,
        run: RDPLiveSession.Run,
        recipient: RDPLiveSession.Recipient<SessionController>,
        context: LiveSessionRunContext
    ) -> RDPConnectionReport {
        RDPSessionClient().run(
            configuration: configuration,
            onGraphicsFrame: run.onGraphicsFrame,
            onInputReady: { input in
                if context.shouldRememberPassword,
                   let credentials = context.credentials,
                   input.connectionContext.credentialsVerifiedBeforeActivation {
                    try? context.keychain.savePassword(context.enteredPassword, for: context.identity)
                    _ = credentials
                }
                recipient.deliver { controller in
                    controller.inputSession = input
                    controller.onSessionStateChange?()
                }
            },
            onDisplayControlReady: { displayControl in
                recipient.deliver { controller in
                    controller.displayControlSession = displayControl
                    controller.lastSentDisplayRequest = nil
                    controller.scheduleResizeIfNeeded()
                }
            },
            onClipboardReady: { clipboardSession in
                recipient.deliver { $0.clipboard.attach(clipboardSession) }
            },
            onClipboardText: { text, copyNumber in
                recipient.deliver { $0.clipboard.receiveText(text, copyNumber: copyNumber) }
            },
            onClipboardFileGroupDescriptor: { descriptorList, copyNumber in
                recipient.deliver { $0.clipboard.receiveFileList(descriptorList, copyNumber: copyNumber) }
            },
            onClipboardRemoteCopyUnavailable: { isEmpty, copyNumber in
                recipient.deliver { $0.clipboard.receiveRemoteCopyUnavailable(isEmpty: isEmpty, copyNumber: copyNumber) }
            },
            onClipboardLocalFilePasteProgress: { progress in
                recipient.deliver { $0.clipboard.receiveLocalFilePasteProgress(progress) }
            },
            onAudioSample: { sample in
                recipient.deliver { controller in
                    guard controller.audioEnabled else { return }
                    _ = try? controller.audioPlayer.enqueue(sample)
                }
            },
            audioPlaybackDelay: { context.audioPlayer.playbackDelay },
            onCertificate: { certificateInfo in
                Self.evaluateCertificate(certificateInfo, context: context, recipient: recipient)
            },
            storedClientLicenseProvider: { try? context.keychain.clientLicense(for: context.identity) },
            onClientLicenseIssued: { license in try? context.keychain.saveClientLicense(license, for: context.identity) },
            onWireReceive: run.onWireReceive,
            liveReport: run.liveReport,
            cancellation: run.cancellation
        )
    }

    private nonisolated static func evaluateCertificate(
        _ certificateInfo: RDPServerCertificateInfo,
        context: LiveSessionRunContext,
        recipient: RDPLiveSession.Recipient<SessionController>
    ) {
        let refusal: RDPServerCertificateRefusal? = if context.allowMissingOnce && certificateInfo.sha256 == nil {
            nil
        } else {
            context.trustStore.refusal(
                of: certificateInfo,
                port: context.target.port,
                acceptsUntrusted: context.acceptsConfiguredUntrusted,
                sessionApprovedKeys: context.approvedKeys
            )
        }
        if refusal != nil {
            context.cancellation.cancel()
        }
        recipient.deliver { controller in
            controller.handleCertificate(certificateInfo, port: context.target.port, refusal: refusal)
        }
    }

    public func disconnect() {
        guard activeSession != nil else {
            return
        }
        cancelActiveSessionOnly()
        detachSessionChannels()
        framePresenter.clear()
        hasPresentedFrame = false
        phase = .disconnected(.cancelled)
        onSessionStateChange?()
    }

    public func close() {
        guard !didClose else {
            return
        }
        didClose = true
        clipboardPollingTask?.cancel()
        clipboardPollingTask = nil
        cancelActiveSessionOnly()
        detachSessionChannels()
        framePresenter.clear()
        onSessionStateChange?()
    }

    // MARK: - Certificate & Security Actions

    public func trustCertificateAndReconnect() {
        guard let key = currentCertificateTrustKey() else {
            return
        }
        certificateTrustStore.trust(key)
        connect()
    }

    public func connectOnceIgnoringCertificate() {
        if let key = currentCertificateTrustKey() {
            sessionApprovedCertificateKeys.insert(key)
        } else {
            allowMissingFingerprintOnce = true
        }
        connect()
    }

    public func forgetTrustedCertificate() {
        guard let key = currentCertificateTrustKey() else {
            return
        }
        sessionApprovedCertificateKeys.remove(key)
        certificateTrustStore.removeTrust(key)
        certificateTrustedByApp = false
    }

    public func allowLegacyCredSSPAndReconnect() {
        guard legacyCredSSPConsent.allow() else {
            return
        }
        connect()
    }

    public func retryWithUpdatedCredentials() {
        draft.username = retryUsername
        draft.password = retryPassword
        connect()
    }

    // MARK: - Live Session Options

    public func setClipboardEnabled(_ enabled: Bool) {
        clipboardEnabled = enabled
        draft.clipboardEnabled = enabled
        clipboard.setSharingEnabled(enabled)
        onSessionStateChange?()
    }

    public func setAudioEnabled(_ enabled: Bool) {
        audioEnabled = enabled
        draft.audioEnabled = enabled
        if !enabled {
            audioPlayer.reset()
        }
        onSessionStateChange?()
    }

    public func setUseMacKeyboardLayout(_ enabled: Bool) {
        useMacKeyboardLayout = enabled
        draft.useMacKeyboardLayout = enabled
        onSessionStateChange?()
    }

    public func updateSurfaceMetrics(pointSize: CGSize, backingScaleFactor: CGFloat) {
        guard pointSize.width > 0, pointSize.height > 0 else {
            return
        }
        let normalizedScale = backingScaleFactor > 0 ? backingScaleFactor : 1
        guard surfacePointSize != pointSize || surfaceScaleFactor != normalizedScale else {
            return
        }
        surfacePointSize = pointSize
        surfaceScaleFactor = normalizedScale
        scheduleResizeIfNeeded()
    }
}

// MARK: - Private Handlers

private extension SessionController {
    func handleFrameShown(_ presentation: RDPDecodedFramePresentation) {
        let metadata = RDPFrameMetadata(presentation.frame)
        latestFrame = metadata
        if !hasPresentedFrame {
            hasPresentedFrame = true
        }
        if case .connecting = phase {
            phase = .connected
            onSessionStateChange?()
        }
    }

    func handleCertificate(
        _ certificateInfo: RDPServerCertificateInfo,
        port: UInt16,
        refusal: RDPServerCertificateRefusal?
    ) {
        serverCertificate = certificateInfo
        certificateTrustedByApp = certificateTrustStore.isTrusted(
            host: certificateInfo.host,
            port: port,
            sha256: certificateInfo.sha256
        )
        certificateAcceptedUntrusted = (refusal == nil && !certificateInfo.trusted && !certificateTrustedByApp)

        guard let refusal else {
            return
        }

        // Connection was already cancelled synchronously inside onCertificate.
        activeSession = nil
        detachSessionChannels()
        framePresenter.clear()
        hasPresentedFrame = false
        phase = .certificatePrompt(CertificatePromptState(
            refusal: refusal,
            host: certificateInfo.host,
            port: port,
            sha256: certificateInfo.sha256
        ))
        onSessionStateChange?()
    }

    func handleSessionEnded(report: RDPConnectionReport, target: RDPConnectionTarget) {
        framePresenter.flush()
        let certificateHost = serverCertificate?.host ?? target.host
        if let trusted = report.certificateTrusted {
            serverCertificate = RDPServerCertificateInfo(
                trusted: trusted,
                sha256: report.certificateSHA256,
                warnings: report.warnings,
                host: certificateHost
            )
        }
        certificateTrustedByApp = certificateTrustStore.isTrusted(
            host: certificateHost,
            port: target.port,
            sha256: report.certificateSHA256
        )

        legacyCredSSPConsent.connectionEnded(report: report)
        detachSessionChannels()
        activeSession = nil

        if let offer = legacyCredSSPConsent.offer {
            phase = .legacyCredSSPPrompt(version: offer.version, host: offer.target.host)
        } else {
            let summary = SessionEndSummary(report: report, showedDesktop: hasPresentedFrame)
            if summary.offersCredentialsRetry {
                retryUsername = draft.username
                retryPassword = draft.password
            }
            phase = .disconnected(summary)
        }
        onSessionStateChange?()
    }

    func currentCertificateTrustKey() -> RDPServerCertificateTrustKey? {
        guard let sha256 = serverCertificate?.sha256 else {
            return nil
        }
        let host = serverCertificate?.host ?? draft.host
        return RDPServerCertificateTrustKey(host: host, port: draft.port, sha256: sha256)
    }

    func cancelActiveSessionOnly() {
        activeSession?.cancel()
        activeSession = nil
    }

    func detachSessionChannels() {
        pendingResizeTask?.cancel()
        pendingResizeTask = nil
        lastSentDisplayRequest = nil
        inputSession = nil
        displayControlSession = nil
        clipboard.detach()
        audioPlayer.reset()
        clipboardPollingTask?.cancel()
        clipboardPollingTask = nil
        framePresenter.isPacing = false
    }

    func startClipboardPolling() {
        clipboardPollingTask?.cancel()
        clipboardPollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else {
                    return
                }
                clipboard.poll()
            }
        }
    }

    func scheduleResizeIfNeeded() {
        guard displayControlSession != nil,
              surfacePointSize.width > 0,
              surfacePointSize.height > 0
        else {
            return
        }
        let pixelSize = RDPViewerPixelSize(pointSize: surfacePointSize, backingScaleFactor: surfaceScaleFactor)
        let request = pixelSize.displayRequest
        guard request != lastSentDisplayRequest else {
            pendingResizeTask?.cancel()
            pendingResizeTask = nil
            return
        }
        pendingResizeTask?.cancel()
        pendingResizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else {
                return
            }
            guard let displayControlSession,
                  self.lastSentDisplayRequest != request
            else {
                return
            }
            self.lastSentDisplayRequest = request
            displayControlSession.send(request)
        }
    }
}
