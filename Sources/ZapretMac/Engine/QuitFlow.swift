import AppKit

/// Quitting when macOS wants a password to put the proxy settings back. Every
/// app would otherwise keep sending its traffic to a tpws that is gone.
///
/// The quit is called off while the person answers, and asked for again after:
/// the bypass goes on working meanwhile.
final class QuitFlow {
    enum Answer: String { case keepOpen, tryAgain, quitAnyway }

    private let ask: () async -> Answer
    private let quit: () -> Void
    private var isAsking = false
    private var quitsAnyway = false

    /// The self-test passes its own answers and its own way to quit.
    init(ask: @escaping () async -> Answer = QuitFlow.showAlert, quit: @escaping () -> Void = { NSApp.terminate(nil) }) {
        self.ask = ask
        self.quit = quit
    }

    /// True: quit now. False: not yet, and `quit` is called when it is time.
    func mayQuit(_ model: AppModel, sessionEnds: Bool) -> Bool {
        if quitsAnyway { return true }
        // Logging out, restarting, and shutting down never wait for an answer.
        // What macOS refuses stays saved, and the next launch asks.
        if sessionEnds { model.releaseProxyNow(); return true }
        if isAsking { return false }
        // While a password prompt is open its answer decides what there is to put back.
        if !model.proxy.isBusy, model.releaseProxyNow() { return true }
        isAsking = true
        Task {
            quitsAnyway = await askUntilDone(model)
            isAsking = false
            guard quitsAnyway else { model.staysOpen(); return }
            quit()
            // Still here: something else stopped the quit, and the next one asks again.
            quitsAnyway = false
        }
        return false
    }

    private func askUntilDone(_ model: AppModel) async -> Bool {
        while await !model.releaseProxyToQuit() {
            switch await ask() {
            case .keepOpen: return false
            case .tryAgain: continue
            case .quitAnyway: return true
            }
        }
        return true
    }

    /// The quit comes from a logout, a restart, or a shutdown: macOS says so in the event.
    static func sessionEnds(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEQuitApplication) else { return false }
        let reason = AEKeyword(kAEQuitReason)
        return event.attributeDescriptor(forKeyword: reason) != nil || event.paramDescriptor(forKeyword: reason) != nil
    }

    private static func showAlert() async -> Answer {
        // A test run never waits for a person.
        guard !Store.isOverridden else {
            return SystemProxy.testAnswer(["-quit-alert"]).flatMap(Answer.init) ?? .quitAnyway
        }
        return await withCheckedContinuation { continuation in
            // Not inside this task: the alert's own loop must leave the main queue running.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { continuation.resume(returning: runAlert()) }
            }
        }
    }

    private static func runAlert() -> Answer {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Sites will not open after you quit")
        alert.informativeText = String(localized: "This Mac's proxy settings still point to ZapretMac, and macOS needs an administrator password to put them back. If you quit now, sites will not open until ZapretMac is open again.")
        alert.addButton(withTitle: String(localized: "Keep ZapretMac Open"))
        alert.addButton(withTitle: String(localized: "Try Again"))
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        // An open alert would stop a logout that starts meanwhile.
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        defer { center.removeObserver(observer) }
        NSApp.activate()
        return switch alert.runModal() {
        case .alertSecondButtonReturn: .tryAgain
        case .alertThirdButtonReturn: .quitAnyway
        default: .keepOpen
        }
    }
}
