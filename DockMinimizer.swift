// DockMinimizer.swift
// A macOS menu bar app that minimizes the frontmost window when you
// click the already-active app's dock icon.
//
// === Compile ===
//   swiftc -o DockMinimizer DockMinimizer.swift
//
// === Run ===
//   ./DockMinimizer
//
// === Install as Login Item ===
//   1. Copy the binary somewhere permanent:
//        cp DockMinimizer /usr/local/bin/DockMinimizer
//   2. Create a LaunchAgent plist:
//        cp com.stoyan.dockminimizer.plist ~/Library/LaunchAgents/
//   3. Load it:
//        launchctl load ~/Library/LaunchAgents/com.stoyan.dockminimizer.plist
//   To unload:
//        launchctl unload ~/Library/LaunchAgents/com.stoyan.dockminimizer.plist
//
// === Test Instructions ===
//   1. Compile and run: swiftc -o DockMinimizer DockMinimizer.swift && ./DockMinimizer
//   2. Grant Accessibility permission when prompted (System Settings → Privacy & Security → Accessibility)
//   3. Relaunch after granting permission
//   4. Verify the menu bar icon appears (a small minimize icon)
//   5. Open any app (e.g. Finder, Safari, Terminal)
//   6. Click that app's dock icon while it's already the active/frontmost app
//   7. Its frontmost window should minimize to the dock
//   8. Test with multiple apps to confirm it works across different applications
//   9. Click the menu bar icon → Quit to stop
//
// === How It Works ===
//   - Installs a CGEvent tap (listen-only) to observe all left mouse clicks
//   - When a click lands on the Dock, checks if the clicked icon matches the frontmost app
//   - If it does (meaning the app was already active), minimizes its frontmost window
//   - Uses the Accessibility API for both element detection and window manipulation

import Cocoa
import ApplicationServices

// MARK: - App Delegate

class DockMinimizer: NSObject, NSApplicationDelegate {
    static var shared: DockMinimizer!

    private var statusItem: NSStatusItem!
    var eventTap: CFMachPort?
    private var dockPID: pid_t = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        DockMinimizer.shared = self


        guard requestAccessibility() else {
    
            NSApp.terminate(nil)
            return
        }

        cacheDockPID()

        setupStatusItem()

        setupEventTap()

    }

    // MARK: - Accessibility

    private func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary

        if AXIsProcessTrustedWithOptions(options) {
            return true
        }

        let alert = NSAlert()
        alert.messageText = "Accessibility Permission Required"
        alert.informativeText = """
            DockMinimizer needs Accessibility access to detect dock clicks \
            and minimize windows.

            Grant access in System Settings → Privacy & Security → Accessibility, \
            then relaunch the app.
            """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Quit")

        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }

    // MARK: - Dock PID

    private func cacheDockPID() {
        if let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
            dockPID = dock.processIdentifier
        }
    }

    // MARK: - Status Item

    private func makeIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.controlTextColor.setStroke()
            // Small horizontal line near the bottom — the universal "minimize" symbol
            let path = NSBezierPath()
            path.lineWidth = 2.0
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: 4, y: 4))
            path.line(to: NSPoint(x: 14, y: 4))
            path.stroke()
            return true
        }
        image.isTemplate = true  // Adapts to light/dark menu bar
        return image
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = makeIcon()
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "DockMinimizer Running", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    // MARK: - Event Tap

    private func setupEventTap() {
        let eventMask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: eventTapCallback,
            userInfo: nil
        ) else {
            print("Error: Failed to create event tap. Is Accessibility granted?")
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // MARK: - Click Handling

    func handleClick(at point: CGPoint) {
        guard dockPID > 0 else { return }


        // Find the AX element at the click position
        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &elementRef) == .success,
              let element = elementRef else {
            return
        }

        // Verify the element belongs to the Dock
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard pid == dockPID else { return }

        // Get the title of the clicked dock item
        var titleRef: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef)
        guard let clickedTitle = titleRef as? String, !clickedTitle.isEmpty else { return }

        // Check if the clicked dock item matches the current frontmost app
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let appName = frontApp.localizedName,
              clickedTitle == appName else {
            return
        }

        let frontPID = frontApp.processIdentifier

        // Check if the app has any visible (non-minimized) windows RIGHT NOW,
        // before macOS processes the click. If all windows are minimized,
        // the user is clicking to restore — don't minimize.
        guard hasVisibleWindows(pid: frontPID) else { return }

        // Delay slightly so the system processes the click first,
        // then verify the same app is still frontmost (no app switch happened)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let currentFront = NSWorkspace.shared.frontmostApplication,
                  currentFront.processIdentifier == frontPID else {
                return
            }
            self.minimizeFrontmostWindow(pid: frontPID)
        }
    }

    // MARK: - Window State

    private func hasVisibleWindows(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: AnyObject?
        AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard let windows = windowsRef as? [AXUIElement] else { return false }

        for window in windows {
            var minimizedRef: AnyObject?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimizedRef)
            if let isMinimized = minimizedRef as? Bool, !isMinimized {
                return true
            }
        }
        return false
    }

    // MARK: - Minimize

    private func minimizeFrontmostWindow(pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)

        var windowsRef: AnyObject?
        AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard let windows = windowsRef as? [AXUIElement], let frontWindow = windows.first else {
            return
        }

        // Skip if already minimized
        var minimizedRef: AnyObject?
        AXUIElementCopyAttributeValue(frontWindow, kAXMinimizedAttribute as CFString, &minimizedRef)
        if let isMinimized = minimizedRef as? Bool, isMinimized { return }

        AXUIElementSetAttributeValue(frontWindow, kAXMinimizedAttribute as CFString, true as CFTypeRef)
    }
}

// MARK: - CGEvent Tap Callback (C-compatible free function)

func eventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // Re-enable the tap if macOS disabled it due to timeout
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = DockMinimizer.shared?.eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }

    DockMinimizer.shared?.handleClick(at: event.location)
    return Unmanaged.passUnretained(event)
}

// MARK: - Entry Point

let app = NSApplication.shared
let delegate = DockMinimizer()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
