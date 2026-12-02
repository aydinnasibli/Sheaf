import AppKit
import Foundation
import Testing
@testable import Sheaf

@MainActor
struct FrontReaderWindowTests {
    /// The menus act on the reading window in front. While Sheaf comes to
    /// the front, AppKit can report that a window became key and still say
    /// no window is key when asked; the window it reported counts, or the
    /// menus stay off (Find, ⌘F, did nothing).
    @Test func theWindowThatBecameKeyIsInFront() {
        let state = ReaderWindow(kind: .pdf(UUID()))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        FrontReaderWindow.shared.register(state, in: window)
        // The tests run with Sheaf in the background: AppKit says no window is key.
        #expect(FrontReaderWindow.shared.window == nil)

        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(FrontReaderWindow.shared.window === state)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(FrontReaderWindow.shared.window == nil)
    }
}
