pragma Singleton
import QtQuick

// Colours come from the system's own palette: KDE colour scheme, Windows accent colour, macOS appearance.
// Only when Settings ask for the other of light and dark than the system has, plain greys stand in.
QtObject {
    id: root
    property string mode: "system" // system, light, dark
    property bool motion: true // Settings > View > Animations
    function ms(time) { return motion ? time * 1.25 : 0 }
    readonly property SystemPalette sys: SystemPalette {}
    function light(c) { return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b }
    function mix(a, b, t) { return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1) }
    function veil(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
    readonly property bool sysDark: light(sys.window) < 0.5
    readonly property bool dark: mode === "dark" || mode !== "light" && sysDark
    readonly property bool own: dark !== sysDark

    readonly property color panel: own ? (dark ? "#292929" : "#efefef") : sys.window
    readonly property color back: own ? (dark ? "#1c1c1c" : "#ffffff") : sys.base
    readonly property color ink: own ? (dark ? "#f5f5f5" : "#1f1f1f") : sys.windowText
    readonly property color dim: mix(ink, panel, 0.32)
    readonly property color accent: sys.highlight
    readonly property color accentInk: sys.highlightedText
    readonly property color hover: veil(ink, 0.08)
    readonly property color field: veil(ink, 0.09)
    readonly property color chosen: veil(ink, 0.22)
    readonly property color empty: mix(back, ink, 0.09)
    readonly property color popup: panel
    readonly property color line: mix(panel, ink, 0.2)
}
