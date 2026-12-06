// SPDX-License-Identifier: GPL-3.0-or-later
// AetherOS Dock settings page (Right-click → Dock Settings…).
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kcmutils as KCMUtils
import org.kde.kirigami as Kirigami

KCMUtils.SimpleKCM {
    property alias cfg_magnification: magnifyBox.checked
    property alias cfg_zoom: zoomSlider.value
    property alias cfg_showTrash: trashBox.checked
    property alias cfg_clickMinimizes: minimizeBox.checked
    property alias cfg_bounceOnLaunch: bounceBox.checked

    Kirigami.FormLayout {
        QQC2.CheckBox {
            id: magnifyBox
            Kirigami.FormData.label: i18n("Magnification:")
            text: i18n("Enlarge icons under the pointer")
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Amount:")
            enabled: magnifyBox.checked
            QQC2.Label { text: i18n("Small") }
            QQC2.Slider {
                id: zoomSlider
                from: 1.2
                to: 2.2
                stepSize: 0.1
                Layout.preferredWidth: Kirigami.Units.gridUnit * 10
            }
            QQC2.Label { text: i18n("Large") }
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.75
            text: i18n("Icons grow inside the dock, so stronger magnification makes resting icons smaller. Make the dock taller (Edit Mode → drag the panel edge) for bigger icons.")
        }
        Item { Kirigami.FormData.isSection: true }
        QQC2.CheckBox {
            id: trashBox
            Kirigami.FormData.label: i18n("Show:")
            text: i18n("Trash at the end of the dock")
        }
        QQC2.CheckBox {
            id: bounceBox
            text: i18n("Bounce icons while apps start")
        }
        QQC2.CheckBox {
            id: minimizeBox
            Kirigami.FormData.label: i18n("Behavior:")
            text: i18n("Clicking the active app minimizes it")
        }
    }
}
