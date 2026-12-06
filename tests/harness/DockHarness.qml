// Headless visual harness for the dock magnification (no Plasma needed):
// same magnify.js and the same spring parameters as DockItem.qml, with
// coloured squares standing in for app icons.
import QtQuick
import "../../src/dock/org.aetheros.dock/contents/ui/magnify.js" as Magnify

Rectangle {
    id: root
    width: 760; height: 120
    color: "#3b4a6b"
    property real pointer: -1
    property real lastPointer: -1
    onPointerChanged: if (pointer >= 0) lastPointer = pointer
    readonly property real zoom: 1.6
    readonly property int spacing: 6
    readonly property real thickness: 88
    readonly property var metrics: Magnify.metrics(thickness, zoom, true)
    readonly property int restSize: metrics.rest
    readonly property int step: restSize + spacing
    readonly property int count: 8
    readonly property int reserveLen: Magnify.reserve(restSize, zoom, 1.0)
    readonly property int contentLength: count * step + 2 * reserveLen
    readonly property var targets: Magnify.targetScales(count, pointer, reserveLen, step, zoom, 1.0)
    readonly property var widths: {
        const w = []; const n = rep.count;
        for (let i = 0; i < n; ++i) { const it = rep.itemAt(i); w.push((it ? it.animScale : 1) * restSize + spacing); }
        return w;
    }
    readonly property bool settled: { let t = 0; for (const v of widths) t += v; return Math.abs(t - count * step) < 0.5; }
    readonly property var placement: Magnify.layout(widths, contentLength, pointer >= 0 ? pointer : (settled ? -1 : lastPointer), reserveLen, step)

    Rectangle {   // the dock's glass plate (in Plasma: the panel background + Liquid Glass)
        id: plate
        width: root.contentLength; height: root.thickness
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom; anchors.bottomMargin: 12
        radius: 20; color: "#55ffffff"; border.color: "#99ffffff"; border.width: 1
        Repeater {
            id: rep
            model: root.count
            delegate: Rectangle {
                required property int index
                property real targetScale: root.targets[index] ?? 1
                property real animScale: targetScale
                Behavior on animScale { SpringAnimation { spring: 4.5; damping: 0.38; mass: 1.0; epsilon: 0.001 } }
                width: root.restSize * animScale; height: width; radius: width * 0.22
                x: (root.placement.xs[index] ?? 0) + root.spacing / 2
                y: root.thickness - root.metrics.padBottom - height
                color: Qt.hsla(index / root.count, 0.65, 0.55, 1)
                Rectangle { visible: index % 3 === 0; width: 4; height: 4; radius: 2; color: "white"
                    anchors.horizontalCenter: parent.horizontalCenter; y: parent.height + 2 }
            }
        }
    }
}
