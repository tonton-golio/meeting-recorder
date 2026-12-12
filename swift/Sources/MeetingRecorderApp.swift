import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var state: AppState?

    func installNotch(state: AppState, openWindow: OpenWindowAction) {
        guard notch == nil else { return }
        self.state = state
        let notch = NotchPanel(state: state)
        self.notch = notch
        state.showMainWindow = { [weak notch] in
            notch?.collapse()
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate()
        }
        state.bootstrap()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        state?.showMainWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state else { return .terminateNow }
        guard state.isRecording || state.isStopping else {
            state.recordingStore.flush()
            return .terminateNow
        }
        Task {
            await state.stopRecordingAndWait()
            state.recordingStore.flush()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct MeetingRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Meeting Recorder", id: "main") {
            MainView(state: state, recordingStore: state.recordingStore)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    appDelegate.installNotch(state: state, openWindow: openWindow)
                }
                .onDisappear {
                    state.recordingStore.flush()
                    NSApp.setActivationPolicy(.accessory)
                }
        }
        .defaultSize(width: 940, height: 620)
    }
}

/// A nonactivating panel keeps recording controls available after the window closes.
@MainActor
private final class NotchPanel: NSPanel {
    private let state: AppState
    private var expanded = false
    private var outsideClick: Any?
    private var localClick: Any?

    init(state: AppState) {
        self.state = state
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        NotificationCenter.default.addObserver(self, selector: #selector(positionPanel),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        positionPanel()
        orderFrontRegardless()
    }

    @objc private func positionPanel() {
        let view = NotchView(state: state, expanded: expanded) { [weak self] in
            self?.togglePanel()
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
            self?.anchor(size)
        }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        anchor(host.fittingSize)
    }

    private func anchor(_ size: CGSize) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.screens.first else { return }
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        setFrame(NSRect(x: round(screen.frame.midX - size.width / 2), y: top - size.height,
                        width: size.width, height: size.height), display: true)
    }

    private func togglePanel() {
        if expanded { collapse(); return }
        expanded = true
        positionPanel()
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.collapse()
        }
        localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if event.window !== self { self?.collapse() }
            return event
        }
    }

    func collapse() {
        guard expanded else { return }
        expanded = false
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        outsideClick = nil
        localClick = nil
        positionPanel()
    }
}
