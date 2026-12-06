// SPDX-License-Identifier: GPL-3.0-or-later
// One "get this ready now" row: icon, explanation, action button and live status.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Frame {
    id: row
    property string taskId
    property string iconName
    property string title
    property string description
    property string actionText: qsTr("Set up")
    property string state_: "idle"        // idle | running | done | failed
    property string message
    signal triggered()

    Layout.fillWidth: true
    padding: 14
    background: Rectangle {
        radius: 12
        color: Qt.alpha(row.palette.text, 0.03)
        border.color: Qt.alpha(row.palette.text, 0.12)
    }

    Connections {
        target: backend
        function onTaskChanged(task, state, message) {
            if (task !== row.taskId) return;
            row.state_ = state;
            row.message = message;
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 14
        Button {
            icon.name: row.iconName
            icon.width: 32
            icon.height: 32
            flat: true
            enabled: false
            Layout.alignment: Qt.AlignTop
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Label { text: row.title; font.bold: true; font.pixelSize: 15 }
            Label { text: row.description; wrapMode: Text.WordWrap; opacity: 0.75; Layout.fillWidth: true }
            RowLayout {
                visible: row.state_ !== "idle"
                spacing: 6
                BusyIndicator { running: row.state_ === "running"; visible: running; Layout.preferredWidth: 20; Layout.preferredHeight: 20 }
                Label {
                    text: (row.state_ === "done" ? "✓ " : row.state_ === "failed" ? "⚠ " : "") + row.message
                    color: row.state_ === "failed" ? "#da4453" : row.state_ === "done" ? "#27ae60" : row.palette.text
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }
        Button {
            text: row.state_ === "done" ? qsTr("Done") : row.actionText
            enabled: row.state_ === "idle" || row.state_ === "failed"
            highlighted: row.state_ !== "done"
            onClicked: row.triggered()
            Layout.alignment: Qt.AlignVCenter
        }
    }
}
