import AppKit
import RDPKit
import RDPKitAppKit
import SwiftUI

public enum AppInfo {
    public static let name = "Viewport"
    public static let helpURLString = "https://github.com/nhfruchter/viewport-rdp"
}

private enum AppWindowID {
    static let connections = "connections"
}

@main
struct ViewportApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = WindowCoordinator()

    var body: some Scene {
        Window(AppInfo.name, id: AppWindowID.connections) {
            ConnectionHubView()
                .environmentObject(coordinator)
                .frame(minWidth: 740, minHeight: 560)
                .autoHideToolbarInFullScreen()
        }
        .defaultSize(width: 820, height: 620)
        .windowStyle(.titleBar)
        .commands {
            NewConnectionCommands(coordinator: coordinator)
            SessionMenuCommands(center: coordinator.commandCenter)
            CommandGroup(replacing: .help) {
                Button("\(AppInfo.name) Help") {
                    if let url = URL(string: AppInfo.helpURLString) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .keyboardShortcut("?", modifiers: .command)
            }
        }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        }
        cleanupStaleClipboardDownloads()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let sessions = RunningSessionsRegistry.shared.sessions
        guard !sessions.isEmpty else {
            return .terminateNow
        }
        for session in sessions {
            session.cancel()
        }
        Task {
            await withTaskGroup(of: Void.self) { group in
                for session in sessions {
                    group.addTask {
                        _ = await session.waitUntilEnded(timeout: 2)
                    }
                }
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func cleanupStaleClipboardDownloads() {
        let keptPaths = RDPPasteboardClipboard.fileDirectoryPaths(on: .general)
        let cutoff = Date().addingTimeInterval(-3600)
        Task.detached(priority: .utility) {
            RDPPasteboardClipboard.removeStaleDownloadDirectories(
                in: SessionController.clipboardDownloadsDirectory,
                changedBefore: cutoff,
                keeping: keptPaths
            )
        }
    }
}

@MainActor
final class WindowCoordinator: ObservableObject {
    @Published private(set) var activeProfileIDs: Set<UUID> = []
    @Published var newConnectionCounter = 0

    let commandCenter = SessionCommandCenter()
    private var windowControllers: [UUID: SessionWindowController] = [:]
    private var pendingNewConnection = false

    func requestNewConnection() {
        pendingNewConnection = true
        newConnectionCounter += 1
    }

    func consumePendingNewConnection() -> Bool {
        guard pendingNewConnection else {
            return false
        }
        pendingNewConnection = false
        return true
    }

    @discardableResult
    func openSession(draft: ConnectionDraft) -> UUID {
        let sessionID = UUID()
        let controller = SessionController(draft: draft)
        let preferredScreen = NSApp.keyWindow?.screen ?? NSScreen.main
        let windowController = SessionWindowController(
            sessionID: sessionID,
            controller: controller,
            commandCenter: commandCenter,
            preferredScreen: preferredScreen
        )
        windowController.onClose = { [weak self] closedID in
            self?.windowControllers.removeValue(forKey: closedID)
            self?.refreshActiveProfiles()
        }
        windowControllers[sessionID] = windowController
        refreshActiveProfiles()
        windowController.showWindow(nil)
        controller.startIfNeeded()
        return sessionID
    }

    private func refreshActiveProfiles() {
        activeProfileIDs = Set(windowControllers.values.compactMap { $0.controller.draft.profileID })
    }
}

struct SessionCommandSnapshot: Equatable {
    var canReconnect: Bool
    var canDisconnect: Bool
    var clipboardEnabled: Bool
    var audioEnabled: Bool
    var useMacKeyboardLayout: Bool
}

@MainActor
final class SessionCommandCenter: ObservableObject {
    @Published private(set) var snapshot: SessionCommandSnapshot?
    private(set) weak var controller: SessionController?

    func publish(from controller: SessionController) {
        self.controller = controller
        let next = SessionCommandSnapshot(
            canReconnect: !controller.canDisconnect,
            canDisconnect: controller.canDisconnect,
            clipboardEnabled: controller.clipboardEnabled,
            audioEnabled: controller.audioEnabled,
            useMacKeyboardLayout: controller.useMacKeyboardLayout
        )
        if snapshot != next {
            snapshot = next
        }
    }

    func withdraw(_ controller: SessionController) {
        guard self.controller === controller else {
            return
        }
        self.controller = nil
        snapshot = nil
    }
}

private struct NewConnectionCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let coordinator: WindowCoordinator

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Connection") {
                coordinator.requestNewConnection()
                openWindow(id: AppWindowID.connections)
            }
            .keyboardShortcut("n", modifiers: .command)
        }
    }
}

private struct SessionMenuCommands: Commands {
    @ObservedObject var center: SessionCommandCenter

    var body: some Commands {
        CommandMenu("Session") {
            Button("Reconnect") {
                center.controller?.connect()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(center.snapshot?.canReconnect != true)

            Button("Disconnect") {
                center.controller?.disconnect()
            }
            .disabled(center.snapshot?.canDisconnect != true)

            Divider()

            Toggle("Share Clipboard", isOn: Binding(
                get: { center.snapshot?.clipboardEnabled == true },
                set: { center.controller?.setClipboardEnabled($0) }
            ))
            .disabled(center.snapshot == nil)

            Toggle("Play Remote Audio", isOn: Binding(
                get: { center.snapshot?.audioEnabled == true },
                set: { center.controller?.setAudioEnabled($0) }
            ))
            .disabled(center.snapshot == nil)

            Toggle("Use Mac Keyboard Layout", isOn: Binding(
                get: { center.snapshot?.useMacKeyboardLayout == true },
                set: { center.controller?.setUseMacKeyboardLayout($0) }
            ))
            .disabled(center.snapshot == nil)
        }
    }
}

extension View {
    @ViewBuilder
    func autoHideToolbarInFullScreen() -> some View {
        if #available(macOS 15.0, *) {
            self.windowToolbarFullScreenVisibility(.onHover)
        } else {
            self
        }
    }
}
