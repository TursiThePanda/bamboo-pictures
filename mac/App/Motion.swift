import SwiftUI

/// How fast things move, and whether they move at all: Settings > View > Animations and Reduce Motion of macOS.
@MainActor enum Motion {
    static var on = true
    static var none: Bool { !on || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func time(_ t: Double) -> Double { none ? 0.01 : t * 1.25 }
    static var quick: Animation? { none ? nil : .easeOut(duration: 0.19) }
}
