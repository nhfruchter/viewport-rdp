import AppKit
import RDPKit
import SwiftUI

@MainActor
final class SessionWindowState: ObservableObject {
    @Published var isFullScreen = false
}

@MainActor
final class SessionWindowController: NSWindowController, NSWindowDelegate {
    let sessionID: UUID
    let controller: SessionController
    private let windowState = SessionWindowState()
    private weak var commandCenter: SessionCommandCenter?
    var onClose: ((UUID) -> Void)?

    init(
        sessionID: UUID,
        controller: SessionController,
        commandCenter: SessionCommandCenter,
        preferredScreen: NSScreen?
    ) {
        self.sessionID = sessionID
        self.controller = controller
        self.commandCenter = commandCenter

        let window = NSWindow()
        window.title = controller.draft.displayTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toolbarStyle = .unifiedCompact
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 480)
        window.backgroundColor = NSColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)

        super.init(window: window)
        window.delegate = self

        let rootView = SessionView(
            controller: controller,
            windowState: windowState,
            onCloseWindow: { [weak window] in
                window?.close()
            }
        )
        window.contentViewController = NSHostingController(rootView: rootView)
        applyInitialFrame(to: window, preferredScreen: preferredScreen)

        controller.onSessionStateChange = { [weak self] in
            self?.publishCommandsIfKey()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }

    func windowDidBecomeKey(_: Notification) {
        publishCommandsIfKey()
    }

    func windowDidResignKey(_: Notification) {
        commandCenter?.withdraw(controller)
    }

    func windowWillClose(_: Notification) {
        commandCenter?.withdraw(controller)
        controller.close()
        onClose?(sessionID)
    }

    func window(
        _: NSWindow,
        willUseFullScreenPresentationOptions _: NSApplication.PresentationOptions
    ) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideDock, .autoHideMenuBar, .autoHideToolbar]
    }

    func windowWillEnterFullScreen(_: Notification) {
        windowState.isFullScreen = true
    }

    func windowDidEnterFullScreen(_: Notification) {
        windowState.isFullScreen = true
    }

    func windowWillExitFullScreen(_: Notification) {
        windowState.isFullScreen = false
    }

    func windowDidExitFullScreen(_: Notification) {
        windowState.isFullScreen = false
    }

    private func publishCommandsIfKey() {
        guard window?.isKeyWindow == true else {
            return
        }
        commandCenter?.publish(from: controller)
    }

    private func applyInitialFrame(to window: NSWindow, preferredScreen: NSScreen?) {
        let visibleFrame = (preferredScreen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(1280, visibleFrame.width * 0.9)
        let height = min(800, visibleFrame.height * 0.9)
        let originX = visibleFrame.midX - width / 2
        let originY = visibleFrame.midY - height / 2
        window.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: false)
    }
}

struct SessionView: View {
    @ObservedObject var controller: SessionController
    @ObservedObject var windowState: SessionWindowState
    let onCloseWindow: () -> Void

    @State private var showCertificatePopover = false
    @State private var copiedFingerprint = false

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.07, blue: 0.09)
                .ignoresSafeArea()

            RemoteDesktopCanvasView(controller: controller)
                .ignoresSafeArea(.container, edges: windowState.isFullScreen ? .all : .bottom)

            if !controller.shouldShowDesktop {
                overlayCard
                    .padding(24)
            }
        }
        .autoHideToolbarInFullScreen()
        .toolbar {
            ToolbarItem(placement: .navigation) {
                statusBadge
            }

            ToolbarItemGroup(placement: .primaryAction) {
                certificateToolbarButton
                clipboardToolbarButton
                audioToolbarButton
                keyboardLayoutToolbarButton
                connectionActionToolbarButton
            }
        }
    }

    // MARK: - Toolbar

    private var statusBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
    }

    private var statusColor: Color {
        switch controller.phase {
        case .connected:
            return .green
        case .connecting:
            return .accentColor
        case .certificatePrompt, .legacyCredSSPPrompt:
            return .orange
        case let .disconnected(summary):
            switch summary.kind {
            case .credentialsRequired:
                return .accentColor
            case .failed:
                return .red
            case .cancelled, .ended:
                return .secondary
            }
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .connected:
            if let frame = controller.latestFrame {
                return String(localized: "Connected · \(frame.width)×\(frame.height)")
            }
            return String(localized: "Connected")
        case .connecting:
            return String(localized: "Connecting")
        case .certificatePrompt:
            return String(localized: "Certificate Review")
        case .legacyCredSSPPrompt:
            return String(localized: "Security Confirmation")
        case let .disconnected(summary):
            return summary.title
        }
    }

    private var certificateToolbarButton: some View {
        Button {
            showCertificatePopover.toggle()
        } label: {
            Image(systemName: certificateIconName)
                .foregroundStyle(certificateIconColor)
        }
        .help("Certificate Details")
        .popover(isPresented: $showCertificatePopover, arrowEdge: .bottom) {
            certificatePopoverContent
        }
    }

    private var certificateIconName: String {
        if controller.certificateTrustedByApp {
            return "checkmark.shield.fill"
        }
        if controller.certificateAcceptedUntrusted {
            return "exclamationmark.shield.fill"
        }
        if controller.serverCertificate?.trusted == true {
            return "lock.fill"
        }
        if case .certificatePrompt = controller.phase {
            return "exclamationmark.shield.fill"
        }
        return "lock"
    }

    private var certificateIconColor: Color {
        if controller.certificateTrustedByApp || controller.serverCertificate?.trusted == true {
            return .green
        }
        if controller.certificateAcceptedUntrusted {
            return .orange
        }
        if case .certificatePrompt = controller.phase {
            return .orange
        }
        return .secondary
    }

    private var clipboardToolbarButton: some View {
        Button {
            controller.setClipboardEnabled(!controller.clipboardEnabled)
        } label: {
            Image(systemName: controller.clipboardEnabled ? "doc.on.clipboard.fill" : "doc.on.clipboard")
                .foregroundStyle(controller.clipboardEnabled ? Color.accentColor : Color.secondary)
        }
        .help(controller.clipboardEnabled ? "Clipboard Sharing: On" : "Clipboard Sharing: Off")
    }

    private var audioToolbarButton: some View {
        Button {
            controller.setAudioEnabled(!controller.audioEnabled)
        } label: {
            Image(systemName: controller.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                .foregroundStyle(controller.audioEnabled ? Color.accentColor : Color.secondary)
        }
        .help(controller.audioEnabled ? "Remote Audio: On" : "Remote Audio: Off")
    }

    private var keyboardLayoutToolbarButton: some View {
        Button {
            controller.setUseMacKeyboardLayout(!controller.useMacKeyboardLayout)
        } label: {
            Image(systemName: "keyboard")
                .foregroundStyle(controller.useMacKeyboardLayout ? Color.accentColor : Color.secondary)
        }
        .help(controller.useMacKeyboardLayout ? "Mac Keyboard Layout: On" : "Mac Keyboard Layout: Off")
    }

    private var connectionActionToolbarButton: some View {
        Group {
            if controller.canDisconnect {
                Button {
                    controller.disconnect()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .help("Disconnect")
            } else {
                Button {
                    controller.connect()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reconnect (⌘R)")
            }
        }
    }

    // MARK: - Certificate Popover

    private var certificatePopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: certificateIconName)
                    .font(.title3)
                    .foregroundStyle(certificateIconColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(certificatePopoverTitle)
                        .font(.headline)
                    Text(controller.serverCertificate?.host ?? controller.draft.host)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let sha256 = controller.serverCertificate?.sha256 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-256 Fingerprint")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(CertificateTrustStore.formatFingerprint(sha256))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack {
                    Button(copiedFingerprint ? "Copied" : "Copy Fingerprint") {
                        copyFingerprint(sha256)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    if controller.certificateTrustedByApp {
                        Button("Remove Trust", role: .destructive) {
                            controller.forgetTrustedCertificate()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                Text("No server certificate is available yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    private var certificatePopoverTitle: String {
        if controller.certificateTrustedByApp {
            return String(localized: "Trusted in \(AppInfo.name)")
        }
        if controller.certificateAcceptedUntrusted {
            return String(localized: "Untrusted Certificate (Accepted)")
        }
        if controller.serverCertificate?.trusted == true {
            return String(localized: "Verified by macOS")
        }
        return String(localized: "Server Certificate")
    }

    // MARK: - Overlay Cards

    @ViewBuilder
    private var overlayCard: some View {
        switch controller.phase {
        case .connecting, .connected:
            connectingOverlay
        case let .certificatePrompt(prompt):
            certificatePromptOverlay(prompt)
        case let .legacyCredSSPPrompt(_, host):
            legacyCredSSPOverlay(host: host)
        case let .disconnected(summary):
            disconnectedOverlay(summary)
        }
    }

    private var connectingOverlay: some View {
        OverlayCardContainer {
            ProgressView()
                .controlSize(.large)

            VStack(spacing: 4) {
                Text("Connecting to \(controller.draft.displayTitle)")
                    .font(.headline)
                Text("Setting up your remote desktop…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            Button("Cancel") {
                controller.disconnect()
            }
            .buttonStyle(.bordered)
        }
    }

    private func certificatePromptOverlay(_ prompt: CertificatePromptState) -> some View {
        let isChanged = prompt.refusal == .changed
        return OverlayCardContainer {
            Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                .font(.system(size: 36))
                .foregroundStyle(isChanged ? .red : .orange)

            VStack(spacing: 6) {
                Text(isChanged ? "Server Certificate Changed" : "Untrusted Server Certificate")
                    .font(.title3.weight(.semibold))

                Text(isChanged
                    ? "The certificate for \(prompt.host) is different from the one you previously trusted. No credentials have been sent."
                    : "macOS doesn't trust the certificate from \(prompt.host). No credentials have been sent.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let sha256 = prompt.sha256 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("SHA-256 Fingerprint")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(copiedFingerprint ? "Copied" : "Copy") {
                            copyFingerprint(sha256)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    Text(CertificateTrustStore.formatFingerprint(sha256))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 10) {
                Button("Cancel") {
                    onCloseWindow()
                }
                .buttonStyle(.bordered)

                Button("Connect Once") {
                    controller.connectOnceIgnoringCertificate()
                }
                .buttonStyle(.bordered)
                .help("Accept this certificate for this session without saving it")

                Button(isChanged ? "Replace Trust & Connect" : "Trust & Connect") {
                    controller.trustCertificateAndReconnect()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func legacyCredSSPOverlay(host: String) -> some View {
        OverlayCardContainer {
            Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                .font(.system(size: 36))
                .foregroundStyle(.orange)

            VStack(spacing: 6) {
                Text("Outdated Authentication Protocol")
                    .font(.title3.weight(.semibold))

                Text("\(host) uses an older authentication protocol with a security vulnerability. No credentials have been sent. Connect only if you trust this network.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button("Cancel") {
                    onCloseWindow()
                }
                .buttonStyle(.bordered)

                Button("Connect Anyway") {
                    controller.allowLegacyCredSSPAndReconnect()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func disconnectedOverlay(_ summary: SessionEndSummary) -> some View {
        let isSignInPrompt = summary.kind == .credentialsRequired
        let iconName = isSignInPrompt
            ? "lock.circle.fill"
            : (summary.kind == .failed ? "exclamationmark.triangle.fill" : "power")
        let iconColor: Color = isSignInPrompt
            ? .accentColor
            : (summary.kind == .failed ? .red : .secondary)

        return OverlayCardContainer {
            Image(systemName: iconName)
                .font(.system(size: 34))
                .foregroundStyle(iconColor)

            VStack(spacing: 6) {
                Text(summary.title)
                    .font(.title3.weight(.semibold))
                Text(summary.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if summary.offersCredentialsRetry {
                VStack(spacing: 8) {
                    TextField("Username or DOMAIN\\user", text: $controller.retryUsername)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Password", text: $controller.retryPassword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            controller.retryWithUpdatedCredentials()
                        }
                }
                .frame(maxWidth: 280)
            }

            HStack(spacing: 10) {
                Button("Close") {
                    onCloseWindow()
                }
                .buttonStyle(.bordered)

                Button(summary.offersCredentialsRetry ? "Sign In" : "Reconnect") {
                    if summary.offersCredentialsRetry {
                        controller.retryWithUpdatedCredentials()
                    } else {
                        controller.connect()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func copyFingerprint(_ sha256: String) {
        let formatted = CertificateTrustStore.formatFingerprint(sha256)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        copiedFingerprint = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copiedFingerprint = false
        }
    }
}

private struct OverlayCardContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 16) {
            content
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
    }
}
