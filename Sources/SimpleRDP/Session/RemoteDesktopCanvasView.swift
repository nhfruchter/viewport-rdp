import AppKit
import RDPKit
import RDPKitAppKit
import SwiftUI

final class RemoteDesktopHostNSView: NSView {
    private let videoView: RDPRemoteDesktopVideoView
    private let clockView: RDPFramePresentationClock
    private let inputView = RDPRemoteInputView()
    private var lastReportedPointSize: CGSize = .zero
    private var lastReportedScale: CGFloat = 0

    var onSurfaceMetricsChange: ((CGSize, CGFloat) -> Void)?

    init(videoView: RDPRemoteDesktopVideoView, clockView: RDPFramePresentationClock) {
        self.videoView = videoView
        self.clockView = clockView
        super.init(frame: .zero)
        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        videoView.frame = desktopRect
        inputView.frame = bounds
        clockView.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        reportSurfaceMetricsIfNeeded()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
        reportSurfaceMetricsIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        reportSurfaceMetricsIfNeeded()
    }

    func update(
        frame: RDPFrameMetadata?,
        showDesktop: Bool,
        inputSession: RDPInputSession?,
        keyboard: RDPKeyboard,
        usesMacLayoutForText: Bool
    ) {
        let wasHidden = inputView.isHidden
        videoView.isHidden = !showDesktop
        inputView.isHidden = !showDesktop
        inputView.rdpFrame = frame
        inputView.keyboard = keyboard
        inputView.usesMacLayoutForText = usesMacLayoutForText
        inputView.inputSession = showDesktop ? inputSession : nil

        if showDesktop, wasHidden, let window, window.firstResponder === window {
            window.makeFirstResponder(inputView)
        }
        needsLayout = true
    }

    private var desktopRect: CGRect {
        guard let frame = inputView.rdpFrame else {
            return bounds
        }
        return RDPRemoteDisplayViewport(frame: frame, view: self).contentRect
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0).cgColor
        layer?.masksToBounds = true

        videoView.isHidden = true
        inputView.isHidden = true
        addSubview(videoView)
        addSubview(inputView)
        addSubview(clockView)
    }

    private func reportSurfaceMetricsIfNeeded() {
        let nextSize = bounds.size
        let nextScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        guard nextSize.width > 0,
              nextSize.height > 0,
              nextSize != lastReportedPointSize || nextScale != lastReportedScale
        else {
            return
        }
        lastReportedPointSize = nextSize
        lastReportedScale = nextScale
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  lastReportedPointSize == nextSize,
                  lastReportedScale == nextScale
            else {
                return
            }
            onSurfaceMetricsChange?(nextSize, nextScale)
        }
    }
}

struct RemoteDesktopCanvasView: NSViewRepresentable {
    @ObservedObject var controller: SessionController

    func makeNSView(context: Context) -> RemoteDesktopHostNSView {
        let view = RemoteDesktopHostNSView(
            videoView: controller.videoView,
            clockView: controller.framePresenter.clockView
        )
        view.onSurfaceMetricsChange = { [weak controller] size, scale in
            controller?.updateSurfaceMetrics(pointSize: size, backingScaleFactor: scale)
        }
        return view
    }

    func updateNSView(_ nsView: RemoteDesktopHostNSView, context: Context) {
        nsView.update(
            frame: controller.latestFrame,
            showDesktop: controller.shouldShowDesktop,
            inputSession: controller.inputSession,
            keyboard: controller.keyboard,
            usesMacLayoutForText: controller.useMacKeyboardLayout
        )
    }
}
