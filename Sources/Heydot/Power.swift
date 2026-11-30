import AppKit
import IOKit.ps
import SwiftUI

/// What the Mac's power and screen are doing, so the app can do less when it helps the battery
/// or when nobody can see it. Prompts arrive over the hook either way.
@MainActor @Observable
final class Power {
    static let shared = Power()

    private(set) var onBattery = false
    private(set) var lowPowerMode = false
    private(set) var screenOff = false

    /// Checks less often and holds Dot still.
    var saving: Bool { onBattery || lowPowerMode }

    private var tokens: [NSObjectProtocol] = []

    private init() {
        update()
        // Notifications only say when it changes; at launch the screen may already be locked.
        screenOff = Self.locked
        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter, dn = DistributedNotificationCenter.default()
        tokens += [nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Power.shared.update() }
        }]
        // A display that wakes onto the lock screen is still off for our purposes.
        for (center, name, off) in [(ws, NSWorkspace.screensDidSleepNotification, { true }), (ws, NSWorkspace.screensDidWakeNotification, { Power.locked }),
                                    (dn, Notification.Name("com.apple.screenIsLocked"), { true }), (dn, Notification.Name("com.apple.screenIsUnlocked"), { false })] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Power.shared.screenOff = off() }
            })
        }
        // Called on the main run loop whenever a power source changes (plugged in, unplugged).
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated { Power.shared.update() }
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private static var locked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func update() {
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        let type = IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String?
        onBattery = type == kIOPMBatteryPowerKey
    }
}

/// True while the view's window can be seen. A window on another desktop, behind others or ordered out reports false,
/// and animations pause on it: SwiftUI keeps drawing a hidden window's timelines otherwise.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> Watcher { Watcher { visible = $0 } }
    func updateNSView(_ view: Watcher, context: Context) { view.changed = { visible = $0 } }

    final class Watcher: NSView {
        var changed: (Bool) -> Void
        private var token: NSObjectProtocol?

        init(_ changed: @escaping (Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            token.map(NotificationCenter.default.removeObserver)
            token = nil
            guard let window else { return }
            report(window)
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] n in
                MainActor.assumeIsolated { (n.object as? NSWindow).map { self?.report($0) } }
            }
        }

        private func report(_ window: NSWindow) {
            let v = window.occlusionState.contains(.visible)
            DispatchQueue.main.async { self.changed(v) }
        }

        deinit { token.map(NotificationCenter.default.removeObserver) }
    }
}
