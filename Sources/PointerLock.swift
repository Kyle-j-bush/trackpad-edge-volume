import CoreGraphics
import Synchronization

/// Holds the cursor in place by moving it back. This needs no macOS permission.
final class PointerLock: Sendable {
    private let anchor = Mutex<CGPoint?>(nil)

    @MainActor func hold() {
        anchor.withLock { point in
            if point == nil, let now = CGEvent(source: nil)?.location {
                // The cursor only warps to whole points.
                point = CGPoint(x: now.x.rounded(.down), y: now.y.rounded(.down))
            }
        }
        pin()
    }

    /// Safe on any thread. Does nothing unless `hold` started the lock.
    func pin() {
        anchor.withLock { point in
            if let point { _ = CGWarpMouseCursorPosition(point) }
        }
    }

    @MainActor func release() {
        anchor.withLock { point in
            guard point != nil else { return }
            point = nil
            // Ends the short pause macOS puts on mouse movement after a warp.
            _ = CGAssociateMouseAndMouseCursorPosition(1)
        }
    }
}