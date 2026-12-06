/*
    SPDX-License-Identifier: GPL-3.0-or-later
    AetherOS Dock — one icon. Size follows a real damped spring (SpringAnimation),
    so magnification keeps its velocity when the cursor changes direction.
*/
import QtQuick
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

Item {
    id: root

    // provided by the dock
    property var iconSource
    property string label
    property string subLabel
    property bool running: false
    property bool active: false
    property bool attention: false
    property bool startup: false
    property bool bounceEnabled: true
    property bool springEnabled: true
    property real restSize: 48
    property real targetScale: 1
    property int tooltipLocation: PlasmaCore.Types.BottomEdge

    signal clicked(int button)

    // The spring: stiffness 4.5, damping 0.38 → ~8% overshoot, settles in ~250 ms.
    property real animScale: targetScale
    Behavior on animScale {
        enabled: root.springEnabled
        SpringAnimation { spring: 4.5; damping: 0.38; mass: 1.0; epsilon: 0.001 }
    }

    width: restSize * animScale
    height: restSize * animScale

    Accessible.role: Accessible.Button
    Accessible.name: label

    // macOS-style launch bounce while the app starts.
    property real bounce: 0
    transform: Translate { y: -root.bounce }
    SequentialAnimation on bounce {
        running: root.startup && root.bounceEnabled
        loops: Animation.Infinite
        NumberAnimation { to: root.restSize * 0.28; duration: 220; easing.type: Easing.OutQuad }
        NumberAnimation { to: 0; duration: 420; easing.type: Easing.OutBounce }
        PauseAnimation { duration: 120 }
        onRunningChanged: if (!running) root.bounce = 0
    }

    Kirigami.Icon {
        id: icon
        anchors.fill: parent
        source: root.iconSource
        active: hover.hovered
        roundToIconSize: false          // scale smoothly instead of snapping to 16/22/32/48
    }

    // running / active / needs-attention indicator under the icon
    Rectangle {
        visible: root.running || root.attention
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height + 2 + root.bounce
        height: 4
        width: root.active ? 12 : 4
        radius: 2
        color: root.attention ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
        opacity: root.active ? 0.95 : 0.55
        Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    }

    HoverHandler { id: hover }

    TapHandler {
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onTapped: (eventPoint, button) => root.clicked(button)
    }

    PlasmaCore.ToolTipArea {
        anchors.fill: parent
        mainText: root.label
        subText: root.subLabel
        location: root.tooltipLocation
    }
}
