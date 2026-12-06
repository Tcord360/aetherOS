/*
    SPDX-License-Identifier: GPL-3.0-or-later

    AetherOS Dock — an icons-only task manager with macOS-style magnification.

    • Pinned apps and running apps share one row (launchers turn into their
      running window in place); a dot marks running apps, a pill the active one.
    • Hovering magnifies icons with a Gaussian falloff; every icon's size is a
      damped spring. Math lives in magnify.js (unit-tested in tests/).
    • Plasma panels clip whatever is drawn outside the panel window, so icons
      zoom *inside* the dock's glass plate: resting icons are 1/zoom of the
      plate height. The applet keeps a constant width (end margins reserve the
      growth), so the panel never resizes while you hover.
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami
import org.kde.taskmanager as TaskManager
import "magnify.js" as Magnify

PlasmoidItem {
    id: dock

    preferredRepresentation: fullRepresentation

    // ---------------------------------------------------------------- geometry
    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property real thickness: vertical ? width : height
    readonly property bool magnifyEnabled: Plasmoid.configuration.magnification
    readonly property real zoom: Math.min(2.2, Math.max(1.0, Plasmoid.configuration.zoom))
    readonly property real sigma: 1.0
    readonly property int spacing: 8
    readonly property var metrics: Magnify.metrics(thickness, zoom, magnifyEnabled)
    readonly property int restSize: metrics.rest
    readonly property int step: restSize + spacing
    readonly property bool showTrash: Plasmoid.configuration.showTrash
    readonly property int itemCount: taskRepeater.count + (showTrash ? 1 : 0)
    readonly property int reserveLen: magnifyEnabled ? Magnify.reserve(restSize, zoom, sigma) : spacing
    readonly property int contentLength: Math.max(step, itemCount * step + 2 * reserveLen)

    Layout.fillHeight: !vertical
    Layout.fillWidth: vertical
    Layout.minimumWidth: vertical ? -1 : contentLength
    Layout.preferredWidth: vertical ? -1 : contentLength
    Layout.maximumWidth: vertical ? -1 : contentLength
    Layout.minimumHeight: vertical ? contentLength : -1
    Layout.preferredHeight: vertical ? contentLength : -1
    Layout.maximumHeight: vertical ? contentLength : -1

    // ------------------------------------------------------------ magnification
    // Pointer position along the dock, or -1. After the pointer leaves we keep
    // anchoring to its last position until the springs settle, so nothing jumps.
    readonly property real pointerAlong: (hover.hovered && magnifyEnabled)
        ? (vertical ? hover.point.position.y : hover.point.position.x) : -1
    property real lastPointer: -1
    onPointerAlongChanged: if (pointerAlong >= 0) lastPointer = pointerAlong

    readonly property var targets: Magnify.targetScales(itemCount, pointerAlong, reserveLen, step,
                                                        magnifyEnabled ? zoom : 1, sigma)

    // Current (animated) slot widths of every item; re-evaluated as springs move.
    readonly property var widths: {
        const w = [];
        const n = taskRepeater.count;
        for (let i = 0; i < n; ++i) {
            const it = taskRepeater.itemAt(i);
            w.push((it ? it.animScale : 1) * restSize + spacing);
        }
        if (showTrash) {
            w.push(trashItem.animScale * restSize + spacing);
        }
        return w;
    }
    readonly property bool settled: {
        let total = 0;
        for (const v of widths) total += v;
        return Math.abs(total - itemCount * step) < 0.5;
    }
    readonly property real anchorAlong: pointerAlong >= 0 ? pointerAlong : (settled ? -1 : lastPointer)
    readonly property var placement: Magnify.layout(widths, contentLength, anchorAlong, reserveLen, step)

    function slotPos(i) { return (placement.xs[i] ?? 0) + spacing / 2; }
    // Icons grow away from the screen edge, like macOS (bottom dock → upward).
    function crossPos(size) {
        const edge = Plasmoid.location;
        if (edge === PlasmaCore.Types.TopEdge || edge === PlasmaCore.Types.LeftEdge) {
            return metrics.padBottom;
        }
        return thickness - metrics.padBottom - size;
    }

    HoverHandler { id: hover }

    // --------------------------------------------------------------- the model
    TaskManager.ActivityInfo { id: activityInfo }

    TaskManager.TasksModel {
        id: tasksModel
        screenGeometry: Plasmoid.containment.screenGeometry
        activity: activityInfo.currentActivity
        filterByActivity: true
        filterByCurrentVirtualDesktop: false
        filterByScreen: false
        groupMode: TaskManager.TasksModel.GroupApplications
        groupInline: false
        sortMode: TaskManager.TasksModel.SortManual
        separateLaunchers: false
        launchInPlace: true
        hideActivatedLaunchers: true

        onLauncherListChanged: Plasmoid.configuration.launchers = launcherList

        Component.onCompleted: {
            launcherList = Plasmoid.configuration.launchers;
            taskRepeater.model = tasksModel;   // hook up the view only after launchers are loaded
        }
    }

    function roleOf(index, role) { return tasksModel.data(index, role); }

    function activateTask(row) {
        const idx = tasksModel.makeModelIndex(row);
        if (roleOf(idx, TaskManager.AbstractTasksModel.IsGroupParent)) {
            // Several windows: cycle through them, starting with the most recently used.
            const n = tasksModel.rowCount(idx);
            let activeChild = -1, best = 0, bestTime = -1;
            for (let c = 0; c < n; ++c) {
                const ci = tasksModel.makeModelIndex(row, c);
                if (roleOf(ci, TaskManager.AbstractTasksModel.IsActive)) activeChild = c;
                const t = roleOf(ci, TaskManager.AbstractTasksModel.LastActivated);
                const ms = t ? new Date(t).getTime() : 0;
                if (ms > bestTime) { bestTime = ms; best = c; }
            }
            tasksModel.requestActivate(tasksModel.makeModelIndex(row, activeChild >= 0 ? (activeChild + 1) % n : best));
        } else if (!roleOf(idx, TaskManager.AbstractTasksModel.IsLauncher)
                   && roleOf(idx, TaskManager.AbstractTasksModel.IsActive)
                   && Plasmoid.configuration.clickMinimizes) {
            tasksModel.requestToggleMinimized(idx);
        } else {
            tasksModel.requestActivate(idx);   // raises a window, or starts a pinned app
        }
    }

    function taskClicked(row, button, item) {
        if (button === Qt.MiddleButton) {
            tasksModel.requestNewInstance(tasksModel.makeModelIndex(row));
        } else if (button === Qt.RightButton) {
            openMenu(row, item);
        } else {
            activateTask(row);
        }
    }

    // ------------------------------------------------------------ the icons
    Repeater {
        id: taskRepeater

        delegate: DockItem {
            id: task
            required property var model
            required property int index

            iconSource: model.decoration
            label: model.display ?? ""
            subLabel: (model.ChildCount ?? 0) > 1 ? i18np("%1 window", "%1 windows", model.ChildCount) : ""
            running: model.IsWindow === true || model.IsGroupParent === true
            active: model.IsActive === true
            attention: model.IsDemandingAttention === true
            startup: model.IsStartup === true
            bounceEnabled: Plasmoid.configuration.bounceOnLaunch
            springEnabled: dock.magnifyEnabled
            restSize: dock.restSize
            targetScale: dock.targets[index] ?? 1
            tooltipLocation: Plasmoid.location

            x: dock.vertical ? dock.crossPos(width) : dock.slotPos(index)
            y: dock.vertical ? dock.slotPos(index) : dock.crossPos(height)

            onClicked: button => dock.taskClicked(index, button, task)

            // Tell KWin where the icon is, so Magic Lamp minimises into it.
            Timer {
                id: publishTimer
                interval: 250
                onTriggered: tasksModel.requestPublishDelegateGeometry(tasksModel.makeModelIndex(task.index), task)
            }
            onXChanged: publishTimer.restart()
            onYChanged: publishTimer.restart()
            Component.onCompleted: publishTimer.restart()
        }
    }

    DockItem {
        id: trashItem
        visible: dock.showTrash
        iconSource: "user-trash"
        label: i18n("Trash")
        restSize: dock.restSize
        springEnabled: dock.magnifyEnabled
        targetScale: dock.targets[taskRepeater.count] ?? 1
        tooltipLocation: Plasmoid.location
        x: dock.vertical ? dock.crossPos(width) : dock.slotPos(taskRepeater.count)
        y: dock.vertical ? dock.slotPos(taskRepeater.count) : dock.crossPos(height)
        onClicked: button => {
            if (button === Qt.RightButton) {
                dock.openMenu(-1, trashItem);
            } else {
                Qt.openUrlExternally("trash:/");
            }
        }
    }

    // ---------------------------------------------------------- context menu
    property int menuRow: -1
    property url menuLauncherUrl
    property bool menuPinned: false
    property bool menuHasWindow: false

    function openMenu(row, item) {
        menuRow = row;
        if (row >= 0) {
            const idx = tasksModel.makeModelIndex(row);
            menuLauncherUrl = roleOf(idx, TaskManager.AbstractTasksModel.LauncherUrlWithoutIcon) ?? "";
            menuPinned = menuLauncherUrl.toString() !== "" && tasksModel.launcherPosition(menuLauncherUrl) !== -1;
            menuHasWindow = !roleOf(idx, TaskManager.AbstractTasksModel.IsLauncher);
        } else {
            menuLauncherUrl = "";
            menuPinned = false;
            menuHasWindow = false;
        }
        contextMenu.visualParent = item;
        contextMenu.placement = Plasmoid.location === PlasmaCore.Types.TopEdge
            ? PlasmaExtras.Menu.BottomPosedLeftAlignedPopup : PlasmaExtras.Menu.TopPosedLeftAlignedPopup;
        contextMenu.openRelative();
    }

    PlasmaExtras.Menu {
        id: contextMenu

        PlasmaExtras.MenuItem {
            text: i18n("New Window")
            icon: "window-new"
            visible: dock.menuRow >= 0
            onClicked: tasksModel.requestNewInstance(tasksModel.makeModelIndex(dock.menuRow))
        }
        PlasmaExtras.MenuItem {
            text: dock.menuPinned ? i18n("Remove from Dock") : i18n("Keep in Dock")
            icon: dock.menuPinned ? "window-unpin" : "window-pin"
            visible: dock.menuRow >= 0 && dock.menuLauncherUrl.toString() !== ""
            onClicked: dock.menuPinned ? tasksModel.requestRemoveLauncher(dock.menuLauncherUrl)
                                       : tasksModel.requestAddLauncher(dock.menuLauncherUrl)
        }
        PlasmaExtras.MenuItem {
            text: i18n("Open Trash")
            icon: "user-trash"
            visible: dock.menuRow < 0
            onClicked: Qt.openUrlExternally("trash:/")
        }
        PlasmaExtras.MenuItem {
            separator: true
            visible: dock.menuHasWindow
        }
        PlasmaExtras.MenuItem {
            text: i18n("Quit")
            icon: "application-exit"
            visible: dock.menuHasWindow
            onClicked: tasksModel.requestClose(tasksModel.makeModelIndex(dock.menuRow))
        }
        PlasmaExtras.MenuItem { separator: true }
        PlasmaExtras.MenuItem {
            text: i18n("Dock Settings…")
            icon: "configure"
            onClicked: Plasmoid.internalAction("configure").trigger()
        }
    }
}
