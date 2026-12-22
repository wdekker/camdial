//
//  AppDelegate.swift
//  WebcamSettings
//
//  Menu bar extra lifecycle, NSPopover, and detachable floating NSPanel window
//

import Cocoa
import SwiftUI

public final class AppWindowState: ObservableObject {
    @Published public var isVisible: Bool
    @Published public var screenVisibleHeight: CGFloat

    public init(isVisible: Bool = false, screenVisibleHeight: CGFloat = 800) {
        self.isVisible = isVisible
        self.screenVisibleHeight = screenVisibleHeight
    }

    public func updateScreenHeight(_ height: CGFloat?) {
        guard let height = height, height > 0, abs(height - screenVisibleHeight) >= 1 else { return }
        DispatchQueue.main.async {
            if abs(height - self.screenVisibleHeight) >= 1 {
                self.screenVisibleHeight = height
            }
        }
    }
}

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var floatingWindow: NSPanel?
    private let popoverWindowState = AppWindowState(isVisible: false)
    private var panelWindowState: AppWindowState?
    private var isPinned: Bool = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Setup status item in system menu bar
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "video.badge.waveform", accessibilityDescription: "CamDial") {
                image.isTemplate = true
                button.image = image
            } else if let image = NSImage(systemSymbolName: "video.fill", accessibilityDescription: "CamDial") {
                image.isTemplate = true
                button.image = image
            }
            button.action = #selector(togglePopover)
            button.target = self
        }
        self.statusItem = item

        // Setup Popover
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = makeContentController(windowState: popoverWindowState)
        self.popover = pop

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleScreenParametersChanged() {
        popoverWindowState.updateScreenHeight(currentPopoverScreenHeight())
        panelWindowState?.updateScreenHeight(floatingWindow?.screen?.visibleFrame.height)
    }

    private func currentPopoverScreenHeight() -> CGFloat? {
        return statusItem?.button?.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height
    }

    /// Hosts ContentView so the popover / panel size follows the SwiftUI content
    /// (each tab's height, plus the preview when it is open).
    private func makeContentController(windowState: AppWindowState) -> NSHostingController<ContentView> {
        let hosting = NSHostingController(rootView: ContentView(windowState: windowState, onPinToggle: { [weak self] in
            self?.togglePinMode()
        }))
        hosting.sizingOptions = .preferredContentSize
        return hosting
    }

    @objc public func togglePopover() {
        if isPinned, let win = floatingWindow {
            if win.isVisible {
                win.orderOut(nil)
                panelWindowState?.isVisible = false
            } else {
                panelWindowState?.updateScreenHeight(win.screen?.visibleFrame.height)
                panelWindowState?.isVisible = true
                win.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            return
        }

        guard let button = statusItem?.button, let popover = popover else { return }

        if popover.isShown {
            popover.performClose(nil)
        } else {
            popoverWindowState.updateScreenHeight(currentPopoverScreenHeight())
            popoverWindowState.isVisible = true
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func togglePinMode() {
        if isPinned {
            // Unpin: close floating window and restore popover
            panelWindowState?.isVisible = false
            panelWindowState = nil
            floatingWindow?.close()
            floatingWindow = nil
            isPinned = false
            togglePopover()
        } else {
            // Pin: close popover and create floating utility panel
            popoverWindowState.isVisible = false
            popover?.performClose(nil)
            isPinned = true

            let state = AppWindowState(isVisible: true, screenVisibleHeight: NSScreen.main?.visibleFrame.height ?? 800)
            panelWindowState = state

            let panel = NSPanel(
                contentRect: NSRect(x: 200, y: 200, width: 400, height: 460),
                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "CamDial"
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.isMovableByWindowBackground = true
            panel.contentViewController = makeContentController(windowState: state)
            panel.delegate = self
            panel.center()
            state.updateScreenHeight(panel.screen?.visibleFrame.height)
            panel.makeKeyAndOrderFront(nil)
            self.floatingWindow = panel
        }
    }
}

extension AppDelegate: NSPopoverDelegate {
    public func popoverWillShow(_ notification: Notification) {
        popoverWindowState.updateScreenHeight(currentPopoverScreenHeight())
        popoverWindowState.isVisible = true
    }

    public func popoverDidClose(_ notification: Notification) {
        popoverWindowState.isVisible = false
    }
}

extension AppDelegate: NSWindowDelegate {
    /// The pinned panel keeps its top edge fixed as content grows, so near the bottom
    /// of the screen it can extend off-screen. Lift it just enough to stay visible,
    /// without ever pushing the title bar above the top of the screen.
    public func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === floatingWindow,
              let visible = window.screen?.visibleFrame else { return }
        panelWindowState?.updateScreenHeight(visible.height)
        guard window.frame.minY < visible.minY else { return }
        let y = min(visible.minY, visible.maxY - window.frame.height)
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y))
    }

    public func windowDidChangeScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === floatingWindow else { return }
        panelWindowState?.updateScreenHeight(window.screen?.visibleFrame.height)
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === floatingWindow else { return }
        panelWindowState?.isVisible = false
        panelWindowState = nil
        floatingWindow = nil
        isPinned = false
    }
}
