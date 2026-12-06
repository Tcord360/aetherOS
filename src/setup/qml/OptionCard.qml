// SPDX-License-Identifier: GPL-3.0-or-later
// A large, clickable choice card (radio-style) with an optional preview area.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

AbstractButton {
    id: card
    property string title
    property string description
    property bool selected: false
    property bool recommended: false
    default property alias preview: previewArea.data

    checkable: false
    padding: 14
    implicitWidth: 200
    implicitHeight: col.implicitHeight + topPadding + bottomPadding
    hoverEnabled: true
    Accessible.role: Accessible.RadioButton
    Accessible.name: title
    Accessible.description: description

    background: Rectangle {
        radius: 12
        color: card.selected ? Qt.alpha(card.palette.highlight, 0.14)
             : card.hovered ? Qt.alpha(card.palette.text, 0.05) : Qt.alpha(card.palette.text, 0.02)
        border.width: card.selected ? 2 : 1
        border.color: card.selected ? card.palette.highlight : Qt.alpha(card.palette.text, 0.15)
        Behavior on color { ColorAnimation { duration: 120 } }
    }

    contentItem: ColumnLayout {
        id: col
        spacing: 8
        Item {
            id: previewArea
            Layout.fillWidth: true
            Layout.preferredHeight: children.length > 0 ? 84 : 0
            visible: children.length > 0
        }
        RowLayout {
            Layout.fillWidth: true
            Label {
                text: card.title
                font.bold: true
                font.pixelSize: 15
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Label {
                visible: card.recommended
                text: qsTr("Recommended")
                font.pixelSize: 11
                color: card.palette.highlight
            }
        }
        Label {
            text: card.description
            wrapMode: Text.WordWrap
            opacity: 0.75
            Layout.fillWidth: true
        }
    }
}
