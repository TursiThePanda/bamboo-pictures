import QtQuick
import QtQuick.Shapes

// Line icons from the design, on a 16 x 16 grid.
Item {
    id: root
    property string name
    property color color: "white"
    property real size: 16
    readonly property var paths: ({
        all: "M3.5 3h9a1.5 1.5 0 0 1 1.5 1.5v7a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.500v-7A1.5 1.5 0 0 1 3.500 3zM2.500 11l3.500-3.500 3 3 2-2 2.500 2.500",
        star: "M8 2.200l1.800 3.700 4 .6-2.900 2.800.7 4L8 11.400l-3.600 1.900.7-4L2.200 6.500l4-.6z",
        album: "M3.500 5h9a1.500 1.500 0 0 1 1.500 1.500v6a1.500 1.500 0 0 1-1.500 1.500h-9A1.500 1.500 0 0 1 2 12.500v-6A1.500 1.500 0 0 1 3.500 5zM4 3h8",
        folder: "M2 4.500a1 1 0 0 1 1-1h3l1.500 1.500H13a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1z",
        gear: "M10.200 8a2.200 2.200 0 1 1-4.400 0a2.200 2.200 0 1 1 4.400 0zM8 1.800v2M8 12.200v2M1.800 8h2M12.200 8h2M3.600 3.600L5 5M11 11l1.400 1.400M3.600 12.400L5 11M11 5l1.400-1.400",
        search: "M11 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0zM10 10l3.500 3.500",
        tiles: "M2 2h7v5H2zM11 2h3v5h-3zM2 9h3v5H2zM7 9h7v5H7z",
        squares: "M2 2h5v5H2zM9 2h5v5H9zM2 9h5v5H2zM9 9h5v5H9z",
        list: "M5 3h9M5 8h9M5 13h9M2 3h.01M2 8h.01M2 13h.01",
        film: "M3 2.500h10a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1zM2 13h2.500M6.800 13h2.500M11.500 13H14",
        plus: "M8 3.500v9M3.500 8h9",
        chevron: "M4 6l4 4 4-4",
        check: "M3.500 8.500l3 3 6-7",
        close: "M4 4l8 8M12 4l-8 8",
        back: "M10 3L5 8l5 5",
        next: "M6 3l5 5-5 5",
        info: "M14 8a6 6 0 1 1-12 0a6 6 0 1 1 12 0zM8 7.300v3.700M8 5h.01"
    })
    implicitWidth: size
    implicitHeight: size
    Shape {
        width: 16; height: 16
        scale: root.size / 16
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: root.color
            strokeWidth: 1.4
            fillColor: root.name === "starFull" ? root.color : "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root.paths[root.name === "starFull" ? "star" : root.name] ?? "" }
        }
    }
}
