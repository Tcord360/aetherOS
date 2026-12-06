// SPDX-License-Identifier: GPL-3.0-or-later
// AetherOS Setup — first-login wizard (and "Try or Install" on the live ISO).
// Every choice applies immediately, so people see the effect of what they pick.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 960
    height: 660
    minimumWidth: 780
    minimumHeight: 580
    visible: true
    title: qsTr("AetherOS Setup")

    readonly property var steps: backend.live
        ? [{ key: "live", title: qsTr("Welcome") }]
        : [{ key: "welcome", title: qsTr("Welcome") },
           { key: "look", title: qsTr("Appearance") },
           { key: "glass", title: qsTr("Liquid Glass") },
           { key: "dock", title: qsTr("Dock") },
           { key: "apps", title: qsTr("Apps") },
           { key: "done", title: qsTr("All set") }]
    property int current: 0
    readonly property bool lastStep: current === steps.length - 1

    // choices
    property string theme: "light"
    property string accent: "#3daee9"
    property string glass: backend.glassTier
    property bool dockMagnify: true
    property real dockZoom: 1.3
    property string dockSize: "medium"
    property bool dockAutohide: false
    readonly property var dockThickness: ({ small: 65, medium: 79, large: 97 })

    // Dock settings go to Plasma shortly after the last change (no flood while dragging the slider).
    Timer {
        id: dockApply
        interval: 700
        onTriggered: backend.setDock(win.dockMagnify, win.dockZoom, win.dockSize, win.dockAutohide)
    }
    onDockMagnifyChanged: dockApply.restart()
    onDockZoomChanged: dockApply.restart()
    onDockSizeChanged: dockApply.restart()
    onDockAutohideChanged: dockApply.restart()

    function next() {
        if (lastStep) {
            backend.finish();
        } else {
            current += 1;
        }
    }

    component PageTitle: ColumnLayout {
        property string heading
        property string sub
        spacing: 6
        Layout.fillWidth: true
        Label { text: parent.heading; font.pixelSize: 26; font.bold: true }
        Label { text: parent.sub; opacity: 0.75; wrapMode: Text.WordWrap; Layout.fillWidth: true; visible: text !== "" }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ------------------------------------------------------------ sidebar
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 230
            color: Qt.alpha(win.palette.text, 0.04)
            visible: !backend.live

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 24
                spacing: 12

                RowLayout {
                    spacing: 10
                    Image { source: backend.logoUrl; sourceSize: Qt.size(40, 40); visible: source != "" }
                    Label { text: "AetherOS"; font.pixelSize: 20; font.bold: true }
                }
                Item { Layout.preferredHeight: 12 }
                Repeater {
                    model: win.steps
                    delegate: RowLayout {
                        required property var modelData
                        required property int index
                        spacing: 10
                        Rectangle {
                            width: 26; height: 26; radius: 13
                            color: index < win.current ? win.palette.highlight
                                 : index === win.current ? Qt.alpha(win.palette.highlight, 0.2) : "transparent"
                            border.width: index === win.current ? 2 : 1
                            border.color: index <= win.current ? win.palette.highlight : Qt.alpha(win.palette.text, 0.3)
                            Label {
                                anchors.centerIn: parent
                                text: index < win.current ? "✓" : (index + 1)
                                color: index < win.current ? win.palette.highlightedText : win.palette.text
                                font.pixelSize: 12
                                font.bold: true
                            }
                        }
                        Label {
                            text: modelData.title
                            font.bold: index === win.current
                            opacity: index <= win.current ? 1 : 0.55
                        }
                    }
                }
                Item { Layout.fillHeight: true }
                Label {
                    text: qsTr("Everything here can be changed later, and you can reopen this from the app menu: “AetherOS Setup”.")
                    wrapMode: Text.WordWrap
                    opacity: 0.6
                    font.pixelSize: 11
                    Layout.fillWidth: true
                }
            }
        }

        // ------------------------------------------------------------ content
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 32
            spacing: 20

            StackLayout {
                id: stack
                currentIndex: win.current
                Layout.fillWidth: true
                Layout.fillHeight: true

                Repeater {
                    model: win.steps
                    delegate: Loader {
                        required property var modelData
                        sourceComponent: ({ live: livePage, welcome: welcomePage, look: lookPage, glass: glassPage,
                                            dock: dockPage, apps: appsPage, done: donePage })[modelData.key]
                    }
                }
            }

            RowLayout {
                visible: !backend.live
                Layout.fillWidth: true
                Button {
                    text: qsTr("Back")
                    visible: win.current > 0
                    onClicked: win.current -= 1
                }
                Item { Layout.fillWidth: true }
                Label {
                    visible: backend.dryRun
                    text: qsTr("Preview mode — nothing is changed")
                    opacity: 0.5
                }
                Button {
                    text: win.current === 0 ? qsTr("Get Started") : win.lastStep ? qsTr("Start Using AetherOS") : qsTr("Continue")
                    highlighted: true
                    onClicked: win.next()
                }
            }
        }
    }

    // ================================================================ pages
    Component {
        id: livePage
        ColumnLayout {
            spacing: 24
            Item { Layout.fillHeight: true }
            Image { source: backend.logoUrl; sourceSize: Qt.size(96, 96); Layout.alignment: Qt.AlignHCenter; visible: source != "" }
            Label { text: qsTr("Welcome to AetherOS"); font.pixelSize: 30; font.bold: true; Layout.alignment: Qt.AlignHCenter }
            Label {
                text: qsTr("You're running AetherOS from the USB stick or disc. Nothing on this computer has been changed.")
                opacity: 0.75; wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: true
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 20
                OptionCard {
                    Layout.preferredWidth: 300
                    title: qsTr("Try AetherOS")
                    description: qsTr("Look around first. You can start the installer any time from the desktop.")
                    onClicked: backend.finish()
                }
                OptionCard {
                    Layout.preferredWidth: 300
                    selected: true
                    title: qsTr("Install AetherOS")
                    description: qsTr("Put AetherOS on this computer's disk. Takes about 10 minutes; you'll choose where it goes.")
                    onClicked: { backend.startInstaller(); backend.finish(); }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: welcomePage
        ColumnLayout {
            spacing: 18
            Item { Layout.fillHeight: true }
            Image { source: backend.logoUrl; sourceSize: Qt.size(110, 110); visible: source != "" }
            Label { text: qsTr("Welcome to AetherOS"); font.pixelSize: 32; font.bold: true }
            Label {
                text: qsTr("Let's get a few things ready. It takes about a minute.")
                opacity: 0.75; font.pixelSize: 16
            }
            Item { Layout.preferredHeight: 6 }
            Repeater {
                model: [qsTr("Liquid Glass that adapts to your computer and battery"),
                        qsTr("Double-click .exe, .apk, .dmg and .AppImage files — they just open"),
                        qsTr("A dock that magnifies as you point at it")]
                delegate: RowLayout {
                    required property string modelData
                    spacing: 10
                    Rectangle { width: 8; height: 8; radius: 4; color: win.palette.highlight }
                    Label { text: modelData; font.pixelSize: 15 }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: lookPage
        ColumnLayout {
            spacing: 18
            PageTitle { heading: qsTr("Choose your look"); sub: qsTr("Pick light or dark, and a colour for buttons and highlights.") }
            RowLayout {
                spacing: 16
                Repeater {
                    model: [{ key: "light", name: qsTr("Light"), bg: "#eff0f1", fg: "#ffffff", bar: "#dfe1e3" },
                            { key: "dark", name: qsTr("Dark"), bg: "#202326", fg: "#2a2e32", bar: "#31363b" }]
                    delegate: OptionCard {
                        required property var modelData
                        Layout.preferredWidth: 260
                        title: modelData.name
                        description: modelData.key === "light" ? qsTr("Bright and airy.") : qsTr("Easy on the eyes at night.")
                        selected: win.theme === modelData.key
                        onClicked: { win.theme = modelData.key; backend.setTheme(modelData.key); }
                        Rectangle {   // preview: a tiny window on a tiny desktop
                            anchors.fill: parent
                            radius: 8
                            color: modelData.bg
                            Rectangle {
                                x: 18; y: 12; width: parent.width - 36; height: parent.height - 18
                                radius: 6; color: modelData.fg
                                border.color: Qt.alpha("#000000", 0.12)
                                Rectangle { width: parent.width; height: 14; radius: 6; color: modelData.bar }
                                Rectangle { x: 10; y: 26; width: 70; height: 8; radius: 4; color: win.accent }
                                Rectangle { x: 10; y: 42; width: parent.width - 40; height: 6; radius: 3; color: Qt.alpha(modelData.key === "light" ? "#000000" : "#ffffff", 0.25) }
                            }
                        }
                    }
                }
            }
            Label { text: qsTr("Accent colour"); font.bold: true; font.pixelSize: 15 }
            RowLayout {
                spacing: 12
                Repeater {
                    model: ["#3daee9", "#9b59b6", "#e93a9a", "#da4453", "#f67400", "#27ae60", "#7f8c8d"]
                    delegate: AbstractButton {
                        required property string modelData
                        implicitWidth: 34; implicitHeight: 34
                        Accessible.name: modelData
                        onClicked: { win.accent = modelData; backend.setAccent(modelData); }
                        contentItem: Item {}
                        background: Rectangle {
                            radius: 17
                            color: modelData
                            border.width: win.accent === modelData ? 3 : 0
                            border.color: win.palette.text
                        }
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: glassPage
        ColumnLayout {
            spacing: 18
            PageTitle {
                heading: qsTr("Liquid Glass")
                sub: qsTr("Panels, menus and the dock are made of glass that bends what's behind it. Your graphics: %1").arg(backend.graphicsSummary)
            }
            GridLayout {
                columns: 2
                columnSpacing: 16
                rowSpacing: 16
                Layout.fillWidth: true
                Repeater {
                    model: [{ key: "auto", name: qsTr("Automatic"), d: qsTr("Full effect when plugged in, lighter on battery or in a virtual machine."), s: 0.55, r: true },
                            { key: "liquid", name: qsTr("Always full"), d: qsTr("Live blur and refraction everywhere. Uses the most power."), s: 0.7, r: false },
                            { key: "frost", name: qsTr("Light"), d: qsTr("Frosted glass that saves battery and works well in VMs."), s: 0.4, r: false },
                            { key: "tint", name: qsTr("Off"), d: qsTr("Solid, tinted panels. Best for very old or slow computers."), s: 0.05, r: false }]
                    delegate: OptionCard {
                        required property var modelData
                        Layout.fillWidth: true
                        title: modelData.name
                        description: modelData.d
                        recommended: modelData.r
                        selected: win.glass === modelData.key
                        onClicked: { win.glass = modelData.key; backend.setGlass(modelData.key); }
                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: "#4a6fa5" }
                                GradientStop { position: 1; color: "#c06c84" }
                            }
                            Rectangle {   // the "glass" pane; frostier = more opaque white
                                anchors.centerIn: parent
                                width: parent.width * 0.62; height: parent.height * 0.6; radius: 10
                                color: Qt.rgba(1, 1, 1, modelData.key === "tint" ? 0.85 : 0.16 + 0.25 * (1 - modelData.s))
                                border.color: Qt.rgba(1, 1, 1, modelData.s)
                                border.width: 1.5
                            }
                        }
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: dockPage
        ColumnLayout {
            spacing: 16
            PageTitle { heading: qsTr("Your dock"); sub: qsTr("Point at the icons below to try it — this preview works exactly like the real dock.") }
            DockPreview {
                Layout.fillWidth: true
                magnify: win.dockMagnify
                zoom: win.dockZoom
                thickness: win.dockThickness[win.dockSize]
            }
            GridLayout {
                columns: 2
                columnSpacing: 18
                rowSpacing: 12
                Label { text: qsTr("Magnify icons") }
                Switch { checked: win.dockMagnify; onToggled: win.dockMagnify = checked }
                Label { text: qsTr("Magnification"); opacity: win.dockMagnify ? 1 : 0.5 }
                RowLayout {
                    enabled: win.dockMagnify
                    Label { text: qsTr("Subtle"); opacity: 0.7 }
                    Slider {
                        from: 1.2; to: 2.2; stepSize: 0.1
                        value: win.dockZoom
                        onMoved: win.dockZoom = value
                        Layout.preferredWidth: 240
                    }
                    Label { text: qsTr("Strong"); opacity: 0.7 }
                }
                Label { text: qsTr("Size") }
                RowLayout {
                    spacing: 6
                    Repeater {
                        model: [{ key: "small", t: qsTr("Small") }, { key: "medium", t: qsTr("Medium") }, { key: "large", t: qsTr("Large") }]
                        delegate: Button {
                            required property var modelData
                            text: modelData.t
                            checkable: true
                            checked: win.dockSize === modelData.key
                            onClicked: win.dockSize = modelData.key
                        }
                    }
                }
                Label { text: qsTr("Hide automatically") }
                RowLayout {
                    Switch { checked: win.dockAutohide; onToggled: win.dockAutohide = checked }
                    Label {
                        text: win.dockAutohide ? qsTr("Appears when you move the pointer to the bottom edge")
                                               : qsTr("Moves out of the way only when a window covers it")
                        opacity: 0.65
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: appsPage
        ColumnLayout {
            spacing: 14
            PageTitle {
                heading: qsTr("Apps from everywhere")
                sub: qsTr("Optional: get these ready now so the first double-click is instant. If you skip them, they're set up automatically the first time you need them.")
            }
            TaskRow {
                taskId: "windows"
                iconName: "wine"
                title: qsTr("Windows apps (.exe, .msi)")
                description: qsTr("Prepares Wine, so Windows programs and installers open with a double-click.")
                actionText: qsTr("Prepare")
                onTriggered: backend.prepareWindows()
            }
            TaskRow {
                taskId: "android"
                iconName: "waydroid"
                title: qsTr("Android apps (.apk)")
                description: qsTr("Downloads Android (about 1 GB) and runs apps in their own windows. Asks for your password.")
                actionText: qsTr("Set up Android")
                onTriggered: backend.prepareAndroid()
            }
            TaskRow {
                taskId: "flathub"
                iconName: "plasmadiscover"
                title: qsTr("Flathub app store")
                description: qsTr("Thousands of apps in Discover, from Firefox add-ons to games and creative tools.")
                actionText: qsTr("Enable")
                state_: backend.flathubEnabled() ? "done" : "idle"
                message: backend.flathubEnabled() ? qsTr("Already enabled") : ""
                onTriggered: backend.enableFlathub()
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: donePage
        ColumnLayout {
            spacing: 16
            PageTitle { heading: qsTr("You're all set"); sub: qsTr("A few things worth knowing:") }
            Repeater {
                model: [qsTr("Double-click any .exe, .apk, .dmg or .AppImage file. If something can't run, you'll get a clear explanation instead of silence."),
                        qsTr("Right-click those files for more options, like “Run with Proton-GE” for games."),
                        qsTr("Right-click the dock to keep apps in it or open Dock Settings."),
                        qsTr("Discover is your app store; Flathub apps and system updates live there.")]
                delegate: RowLayout {
                    required property string modelData
                    Layout.fillWidth: true
                    spacing: 12
                    Rectangle { width: 8; height: 8; radius: 4; color: win.palette.highlight; Layout.alignment: Qt.AlignTop; Layout.topMargin: 6 }
                    Label { text: modelData; wrapMode: Text.WordWrap; Layout.fillWidth: true; font.pixelSize: 15 }
                }
            }
            Button {
                text: qsTr("Open Discover")
                icon.name: "plasmadiscover"
                onClicked: backend.openDiscover()
            }
            Item { Layout.fillHeight: true }
        }
    }
}
