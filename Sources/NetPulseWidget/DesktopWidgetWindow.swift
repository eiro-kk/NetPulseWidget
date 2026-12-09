import AppKit
import SwiftUI

/// Hosts SwiftUI content while handling:
/// 1. Smooth drag-to-move with magnetic alignment to macOS system desktop widgets AND sibling app cards.
/// 2. Double-click callback (switches Network <-> Memory card when in Single Card mode).
/// 3. Flicker-free right-click context menu via native AppKit `NSMenu.popUpContextMenu`.
final class ContextMenuHostingView<Content: View>: NSHostingView<Content> {
    var contextMenuProvider: (() -> NSMenu)?
    var onDoubleClick: (() -> Void)?

    private var isDragging = false
    private var didMoveDuringDrag = false
    private var dragStartMouse: CGPoint = .zero
    private var dragStartOrigin: CGPoint = .zero
    private var cachedPeerRects: [CGRect] = []
    private var lastSnappedX: CGFloat?
    private var lastSnappedY: CGFloat?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick {
            onDoubleClick()
            return
        }

        guard let win = window as? DesktopWidgetWindow, !win.isPositionLocked else {
            super.mouseDown(with: event)
            return
        }

        isDragging = true
        didMoveDuringDrag = false
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = win.frame.origin
        lastSnappedX = nil
        lastSnappedY = nil
        if win.isSnapAlignmentEnabled {
            var peers = WidgetSnapEngine.fetchSystemDesktopWidgetRects()
            peers.append(contentsOf: win.extraPeerRects())
            cachedPeerRects = peers
        } else {
            cachedPeerRects = []
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let win = window as? DesktopWidgetWindow, !win.isPositionLocked else {
            super.mouseDragged(with: event)
            return
        }

        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - dragStartMouse.x
        let dy = currentMouse.y - dragStartMouse.y
        if hypot(dx, dy) > 2.0 {
            didMoveDuringDrag = true
        }

        let proposed = CGPoint(
            x: dragStartOrigin.x + dx,
            y: dragStartOrigin.y + dy
        )

        let bypassSnap = event.modifierFlags.contains(.option)
        if win.isSnapAlignmentEnabled && !bypassSnap {
            let screen = NSScreen.screens.first(where: { $0.frame.contains(currentMouse) }) ?? win.screen ?? NSScreen.main
            let result = WidgetSnapEngine.snap(
                proposedOrigin: proposed,
                widgetSize: win.frame.size,
                peerRects: cachedPeerRects,
                screenVisibleFrame: screen?.visibleFrame
            )

            let newlySnappedX = (result.snappedX != nil && result.snappedX != lastSnappedX)
            let newlySnappedY = (result.snappedY != nil && result.snappedY != lastSnappedY)
            if newlySnappedX || newlySnappedY {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
            lastSnappedX = result.snappedX
            lastSnappedY = result.snappedY

            win.setFrameOrigin(result.origin)
        } else {
            lastSnappedX = nil
            lastSnappedY = nil
            win.setFrameOrigin(proposed)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            cachedPeerRects.removeAll()
            if didMoveDuringDrag, let win = window as? DesktopWidgetWindow {
                win.persistCurrentOrigin()
            }
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return contextMenuProvider?()
    }
}

final class DesktopWidgetWindow: NSPanel, NSWindowDelegate {
    private let settings: WidgetSettings
    let cardKind: WidgetCardKind
    var extraPeerRectsProvider: (() -> [CGRect])?
    private var suppressSaveOnMove = false

    var isPositionLocked: Bool {
        settings.isLocked
    }

    var isSnapAlignmentEnabled: Bool {
        settings.enableSnapAlignment
    }

    func extraPeerRects() -> [CGRect] {
        extraPeerRectsProvider?() ?? []
    }

    init(
        cardKind: WidgetCardKind,
        rootView: some View,
        settings: WidgetSettings,
        anchorReferenceFrame: CGRect? = nil,
        onDoubleClick: (() -> Void)? = nil,
        contextMenuProvider: @escaping () -> NSMenu
    ) {
        self.cardKind = cardKind
        self.settings = settings
        let initialSize = settings.widgetSize.cgSize

        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.delegate = self
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.ignoresMouseEvents = false

        let hosting = ContextMenuHostingView(rootView: rootView)
        hosting.contextMenuProvider = contextMenuProvider
        hosting.onDoubleClick = onDoubleClick
        hosting.frame = NSRect(origin: .zero, size: initialSize)
        hosting.autoresizingMask = [.width, .height]
        self.contentView = hosting

        applyWindowLayer(settings.windowLayer)
        applyLockState(settings.isLocked)

        if let saved = settings.savedOrigin(for: cardKind) {
            suppressSaveOnMove = true
            self.setFrameOrigin(clampedToVisibleScreen(origin: saved, size: initialSize))
            suppressSaveOnMove = false
        } else {
            resetToDefaultPosition(anchorFrame: anchorReferenceFrame, persist: cardKind == .network)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func applyWindowLayer(_ layer: WidgetWindowLayer) {
        switch layer {
        case .desktop:
            let desktopIconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
            self.level = NSWindow.Level(rawValue: desktopIconLevel + 2)
            self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .floating:
            self.level = .floating
            self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
    }

    func applyLockState(_ isLocked: Bool) {
        self.isMovable = !isLocked
        self.isMovableByWindowBackground = false
    }

    func applySize(_ preset: WidgetSizePreset) {
        let newSize = preset.cgSize
        var frame = self.frame
        let oldTop = frame.maxY
        frame.size = newSize
        frame.origin.y = oldTop - newSize.height

        // Keep the resized card cleanly inside the current screen's visible bounds
        // (e.g. expanding Small -> Medium while docked near the top-right edge)
        if let visible = (self.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let margin = WidgetSnapEngine.macOSScreenMargin
            if frame.maxX > visible.maxX - margin {
                frame.origin.x = max(visible.minX + margin, visible.maxX - margin - newSize.width)
            }
            if frame.minX < visible.minX + margin {
                frame.origin.x = visible.minX + margin
            }
            if frame.minY < visible.minY + margin {
                frame.origin.y = visible.minY + margin
            }
            if frame.maxY > visible.maxY - margin {
                frame.origin.y = visible.maxY - margin - newSize.height
            }
        }

        self.setFrame(frame, display: true, animate: true)
        settings.saveOrigin(frame.origin, for: cardKind)
    }

    func persistCurrentOrigin() {
        settings.saveOrigin(self.frame.origin, for: cardKind)
    }

    func resetToDefaultPosition(anchorFrame: CGRect? = nil, persist: Bool = true) {
        let size = settings.widgetSize.cgSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = WidgetSnapEngine.macOSScreenMargin
        let gutter: CGFloat = WidgetSnapEngine.macOSWidgetGutter

        let origin: CGPoint
        if cardKind == .memory, let anchor = anchorFrame {
            // Place cleanly 16pt to the right of the network card; if off-screen, 16pt below it
            let rightX = anchor.maxX + gutter
            if rightX + size.width <= visible.maxX - margin {
                origin = CGPoint(x: rightX, y: anchor.origin.y)
            } else {
                let belowY = anchor.minY - gutter - size.height
                if belowY >= visible.minY + margin {
                    origin = CGPoint(x: anchor.origin.x, y: belowY)
                } else {
                    origin = CGPoint(x: max(visible.minX + margin, anchor.minX - gutter - size.width), y: anchor.origin.y)
                }
            }
        } else {
            origin = CGPoint(
                x: visible.maxX - size.width - margin,
                y: visible.maxY - size.height - margin
            )
        }

        suppressSaveOnMove = !persist
        self.setFrameOrigin(origin)
        suppressSaveOnMove = false
        if persist {
            settings.saveOrigin(origin, for: cardKind)
        }
    }

    private func clampedToVisibleScreen(origin: CGPoint, size: CGSize) -> CGPoint {
        let targetRect = NSRect(origin: origin, size: size)
        for screen in NSScreen.screens {
            if screen.frame.intersects(targetRect) {
                return origin
            }
        }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(
            x: visible.maxX - size.width - WidgetSnapEngine.macOSScreenMargin,
            y: visible.maxY - size.height - WidgetSnapEngine.macOSScreenMargin
        )
    }

    func windowDidMove(_ notification: Notification) {
        guard !suppressSaveOnMove else { return }
        settings.saveOrigin(self.frame.origin, for: cardKind)
    }
}
