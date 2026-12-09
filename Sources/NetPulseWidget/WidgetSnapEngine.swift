import AppKit
import CoreGraphics
import Foundation

struct SnapResult: Equatable {
    let origin: CGPoint
    let snappedX: CGFloat?
    let snappedY: CGFloat?
}

/// Discovers native macOS desktop widgets (`NotificationCenter` desktop-layer windows)
/// and computes subtle magnetic alignment coordinates during drag.
enum WidgetSnapEngine {
    /// macOS desktop widget windows (180x180) include 8pt outer shadow padding around the 164x164 visible card.
    static let systemWidgetShadowInset: CGFloat = 8.0
    /// Exact horizontal/vertical spacing between adjacent macOS desktop widgets (164 + 16 + 164 = 344).
    static let macOSWidgetGutter: CGFloat = 16.0
    /// Exact desktop screen edge margin for macOS widgets (8 + 8 = 16).
    static let macOSScreenMargin: CGFloat = 16.0
    /// Magnetic pull radius in points.
    static let defaultSnapThreshold: CGFloat = 14.0

    /// Reads visible screen rectangles (in AppKit bottom-left coordinates) of all
    /// on-screen macOS system desktop widgets without requiring Screen Recording permission.
    static func fetchSystemDesktopWidgetRects() -> [CGRect] {
        let ncPIDs = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
                .map(\.processIdentifier)
        )
        guard !ncPIDs.isEmpty else { return [] }

        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        // Quartz CGWindowBounds uses top-left origin relative to the primary screen (screens[0])
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080.0
        var rects: [CGRect] = []

        for win in infoList {
            guard let pid = win[kCGWindowOwnerPID as String] as? Int32, ncPIDs.contains(pid) else {
                continue
            }
            guard let layer = win[kCGWindowLayer as String] as? Int, layer < 0 else {
                continue
            }
            guard let boundsDict = win[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            // Ignore tiny utility/invisible windows; real widgets are at least ~140x140
            guard cgRect.width >= 120, cgRect.height >= 120 else { continue }

            // Inset by 8pt to match the visible rounded card inside macOS's padded 180x180 widget window
            let visibleQuartz = cgRect.insetBy(dx: systemWidgetShadowInset, dy: systemWidgetShadowInset)
            let appKitY = primaryHeight - visibleQuartz.origin.y - visibleQuartz.height
            let appKitRect = CGRect(
                x: visibleQuartz.origin.x,
                y: appKitY,
                width: visibleQuartz.width,
                height: visibleQuartz.height
            )
            rects.append(appKitRect)
        }

        return rects
    }

    /// Computes magnetic snapped origin for a widget being dragged.
    static func snap(
        proposedOrigin: CGPoint,
        widgetSize: CGSize,
        peerRects: [CGRect],
        screenVisibleFrame: CGRect?,
        threshold: CGFloat = defaultSnapThreshold,
        gutter: CGFloat = macOSWidgetGutter,
        screenMargin: CGFloat = macOSScreenMargin
    ) -> SnapResult {
        let w = widgetSize.width
        let h = widgetSize.height
        let proposedRect = CGRect(origin: proposedOrigin, size: widgetSize)

        var xTargets: [CGFloat] = []
        var yTargets: [CGFloat] = []

        for peer in peerRects {
            // Alignment guides (left/right/center column alignment, top/bottom/center row alignment)
            xTargets.append(peer.minX)
            xTargets.append(peer.maxX - w)
            xTargets.append(peer.midX - w * 0.5)

            yTargets.append(peer.maxY - h)
            yTargets.append(peer.minY)
            yTargets.append(peer.midY - h * 0.5)

            // Adjacent side-by-side gutter snap when roughly in the same horizontal band
            let verticalProximity = max(0, max(peer.minY - proposedRect.maxY, proposedRect.minY - peer.maxY))
            if verticalProximity <= 48 {
                xTargets.append(peer.maxX + gutter)
                xTargets.append(peer.minX - gutter - w)
            }

            // Adjacent vertical stack gutter snap when roughly in the same vertical column
            let horizontalProximity = max(0, max(peer.minX - proposedRect.maxX, proposedRect.minX - peer.maxX))
            if horizontalProximity <= 48 {
                yTargets.append(peer.minY - gutter - h)
                yTargets.append(peer.maxY + gutter)
            }
        }

        // Screen edge margin guides
        if let visible = screenVisibleFrame {
            xTargets.append(visible.minX + screenMargin)
            xTargets.append(visible.maxX - screenMargin - w)
            yTargets.append(visible.maxY - screenMargin - h)
            yTargets.append(visible.minY + screenMargin)
        }

        var finalX = proposedOrigin.x
        var bestXDist = threshold + 0.001
        var snappedXGuide: CGFloat?

        for target in xTargets {
            let d = abs(proposedOrigin.x - target)
            if d < bestXDist {
                bestXDist = d
                finalX = target
                snappedXGuide = target
            }
        }

        var finalY = proposedOrigin.y
        var bestYDist = threshold + 0.001
        var snappedYGuide: CGFloat?

        for target in yTargets {
            let d = abs(proposedOrigin.y - target)
            if d < bestYDist {
                bestYDist = d
                finalY = target
                snappedYGuide = target
            }
        }

        return SnapResult(
            origin: CGPoint(x: round(finalX), y: round(finalY)),
            snappedX: snappedXGuide,
            snappedY: snappedYGuide
        )
    }
}
