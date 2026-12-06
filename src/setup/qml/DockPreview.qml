// SPDX-License-Identifier: GPL-3.0-or-later
// Interactive dock preview: the same magnification math and spring as the real
// AetherOS Dock (magnify.js is shared), so what you hover here is what you get.
import QtQuick
import "../../dock/org.aetheros.dock/contents/ui/magnify.js" as Magnify

Item {
    id: root
    property bool magnify: true
    property real zoom: 1.3
    property real thickness: 80
    property int count: 7
    readonly property int spacing: 6
    readonly property var metrics: Magnify.metrics(thickness, zoom, magnify)
    readonly property int restSize: metrics.rest
    readonly property int step: restSize + spacing
    readonly property int reserveLen: magnify ? Magnify.reserve(restSize, zoom, 1.0) : spacing
    readonly property int contentLength: count * step + 2 * reserveLen
    readonly property real pointer: hover.hovered && magnify ? hover.point.position.x - plate.x : -1
    property real lastPointer: -1
    onPointerChanged: if (pointer >= 0) lastPointer = pointer
    readonly property var targets: Magnify.targetScales(count, pointer, reserveLen, step, magnify ? zoom : 1, 1.0)
    readonly property var widths: {
        const w = [];
        const n = rep.count;
        for (let i = 0; i < n; ++i) {
            const it = rep.itemAt(i);
            w.push((it ? it.animScale : 1) * restSize + spacing);
        }
        return w;
    }
    readonly property bool settled: {
        let t = 0;
        for (const v of widths) t += v;
        return Math.abs(t - count * step) < 0.5;
    }
    readonly property var placement: Magnify.layout(widths, contentLength, pointer >= 0 ? pointer : (settled ? -1 : lastPointer), reserveLen, step)
    readonly property var appColors: ["#3daee9", "#f67400", "#27ae60", "#9b59b6", "#da4453", "#1abc9c", "#7f8c8d"]

    implicitHeight: thickness + 24
    HoverHandler { id: hover }

    Rectangle {   // wallpaper strip
        anchors.fill: parent
        radius: 14
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#4a6fa5" }
            GradientStop { position: 0.5; color: "#7b5ea7" }
            GradientStop { position: 1; color: "#c06c84" }
        }
    }
    Rectangle {
        id: plate
        width: root.contentLength
        height: root.thickness
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 8
        radius: 18
        color: "#40ffffff"
        border.color: "#80ffffff"
        Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Repeater {
            id: rep
            model: root.count
            delegate: Rectangle {
                required property int index
                property real targetScale: root.targets[index] ?? 1
                property real animScale: targetScale
                Behavior on animScale {
                    enabled: root.magnify
                    SpringAnimation { spring: 4.5; damping: 0.38; mass: 1.0; epsilon: 0.001 }
                }
                width: root.restSize * animScale
                height: width
                radius: width * 0.24
                x: (root.placement.xs[index] ?? 0) + root.spacing / 2
                y: root.thickness - root.metrics.padBottom - height
                color: root.appColors[index % root.appColors.length]
                Rectangle {
                    visible: index < 3
                    width: 4; height: 4; radius: 2
                    color: "white"
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.height + 2
                }
            }
        }
    }
}
