import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "KWinModel.js" as KWinModel

PluginComponent {
    id: root

    layerNamespacePlugin: "kwin-support"

    property string variantId: ""
    property var variantData: null
    property bool editingBar: false
    property string _hoveredDesktopId: ""
    property string _renamingId: ""
    property string _renameText: ""

    readonly property string mode: {
        if (variantData && variantData.mode)
            return variantData.mode;
        return pluginData.widgetMode || "workspaces";
    }
    readonly property bool showWorkspaceNames: pluginData.showWorkspaceNames !== false
    readonly property string screenName: parentScreen ? parentScreen.name : ""

    readonly property var desktopList: {
        void KWinService.desktopRevision;
        return KWinService.bridgeReady ? KWinService.desktopsForScreen(root.screenName) : [];
    }
    readonly property var windowList: {
        void KWinService.windowsRevision;
        return KWinService.bridgeReady ? KWinService.windows : [];
    }
    readonly property var activeWindow: {
        void KWinService.windowsRevision;
        void KWinService.activeWindowId;
        return KWinService.bridgeReady ? KWinService.activeWindow : null;
    }
    readonly property string currentDesktopId: {
        void KWinService.desktopRevision;
        return KWinService.bridgeReady ? KWinService.currentDesktopForScreen(root.screenName) : "";
    }
    readonly property var popupWindows: {
        void KWinService.windowsRevision;
        void KWinService.desktopRevision;
        if (!KWinService.bridgeReady)
            return [];
        if (root.mode === "workspaces")
            return KWinModel.queryWindows(KWinService.windowsOnDesktop(root.currentDesktopId), "", KWinService.desktops);
        return KWinModel.queryWindows(KWinService.windows, "", KWinService.desktops);
    }

    readonly property string focusedIcon: root.activeWindow ? iconForWindow(root.activeWindow) : ""
    readonly property string focusedAppName: root.activeWindow ? appNameForWindow(root.activeWindow) : ""
    readonly property string focusedTitle: root.activeWindow ? windowDisplayTitle(root.activeWindow) : ""

    readonly property real dotSize: Math.max(6, Math.round(root.widgetThickness * 0.24))
    readonly property real pillHeight: Math.max(root.dotSize, Math.min(root.widgetThickness - 2, root.textSize + 8))
    readonly property real windowCellSize: Math.max(18, Math.min(root.widgetThickness - 2, root.iconSize + Theme.spacingXS * 2))
    readonly property real popoutRowHeight: 46

    onModeChanged: {
        _renamingId = "";
        _renameText = "";
        root.closePopout();
    }

    pillWheelAction: wheelEvent => {
        if (root.mode !== "workspaces")
            return;
        const delta = wheelEvent.angleDelta.y !== 0 ? wheelEvent.angleDelta.y : wheelEvent.angleDelta.x;
        if (delta === 0)
            return;
        KWinService.stepDesktop(root.screenName, delta > 0 ? -1 : 1);
    }

    function desktopEntryFor(appId) {
        if (!appId)
            return null;
        try {
            return DesktopEntries.heuristicLookup(Paths.moddedAppId(appId));
        } catch (e) {
            return null;
        }
    }

    function iconForWindow(win) {
        if (!win)
            return "";
        const appId = KWinModel.windowAppLabel(win);
        if (!appId)
            return "";
        const entry = desktopEntryFor(appId);
        const path = Paths.getAppIcon(appId, entry);
        return path ? IconThemeService.bareIcon(path) : "";
    }

    function appNameForWindow(win) {
        if (!win)
            return "";
        const appId = KWinModel.windowAppLabel(win);
        if (!appId)
            return "";
        return Paths.getAppName(appId, desktopEntryFor(appId)) || appId;
    }

    function windowDisplayTitle(win) {
        if (!win)
            return "";
        return win.title || KWinModel.windowAppLabel(win) || I18n.trFor("kwinSupport", "Untitled");
    }

    function desktopDisplayName(desktop) {
        if (!desktop)
            return "";
        return desktop.name || I18n.trFor("kwinSupport", "Desktop %1").arg(desktop.number);
    }

    function windowDesktopLabel(win) {
        if (!win)
            return "";
        if (win.onAllDesktops)
            return I18n.trFor("kwinSupport", "All desktops");
        const names = [];
        for (const desktopId of win.desktops || []) {
            const desktop = KWinService.desktopById(desktopId);
            names.push(desktop ? desktopDisplayName(desktop) : desktopId);
        }
        return names.join(", ");
    }

    function windowSubtitle(win) {
        if (!win)
            return "";
        const parts = [];
        const appName = appNameForWindow(win);
        const title = windowDisplayTitle(win);
        if (appName && appName !== title)
            parts.push(appName);
        const desktopLabel = windowDesktopLabel(win);
        if (desktopLabel)
            parts.push(desktopLabel);
        if (win.minimized)
            parts.push(I18n.trFor("kwinSupport", "Minimized"));
        return parts.join(" • ");
    }

    function windowCountForDesktop(desktopId) {
        void KWinService.windowsRevision;
        if (!KWinService.bridgeReady)
            return 0;
        return KWinService.windowsOnDesktop(desktopId).length;
    }

    function desktopLabel(desktop) {
        if (!desktop)
            return "";
        if (root.showWorkspaceNames)
            return desktop.name || String(desktop.number);
        return String(desktop.number);
    }

    function beginRename(desktop) {
        if (!desktop)
            return;
        _renamingId = desktop.id;
        _renameText = desktopDisplayName(desktop);
        Qt.callLater(() => {
            if (renameField)
                renameField.forceActiveFocus();
        });
    }

    function commitRename() {
        if (!_renamingId)
            return;
        const desktopId = _renamingId;
        const value = _renameText.trim();
        _renamingId = "";
        _renameText = "";
        if (value.length > 0)
            KWinService.renameDesktop(desktopId, value);
    }

    function cancelRename() {
        _renamingId = "";
        _renameText = "";
    }

    Component {
        id: addDesktopAction

        DButton {
            text: I18n.trFor("kwinSupport", "Add")
            iconName: "add"
            variant: "text"
            buttonHeight: Theme.buttonHeightXS
            onClicked: KWinService.createDesktop("")
        }
    }

    horizontalBarPill: root.mode === "focused" ? focusedHorizontalPill : (root.mode === "windows" ? windowsHorizontalPill : workspacesHorizontalPill)
    verticalBarPill: root.mode === "focused" ? focusedVerticalPill : (root.mode === "windows" ? windowsVerticalPill : workspacesVerticalPill)

    Component {
        id: workspacesHorizontalPill

        Row {
            spacing: Theme.spacingXS

            DIcon {
                visible: root.desktopList.length === 0
                name: "desktop_windows"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.verticalCenter: parent.verticalCenter
            }

            Repeater {
                model: root.desktopList

                delegate: Rectangle {
                    id: desktopPill

                    required property var modelData
                    readonly property bool active: modelData.active === true
                    readonly property bool hovered: root._hoveredDesktopId === modelData.id
                    readonly property bool expanded: root.showWorkspaceNames || active || hovered
                    readonly property string title: root.desktopLabel(modelData)
                    readonly property real labelWidth: Math.min(desktopLabelText.implicitWidth, 96)

                    width: expanded ? labelWidth + Theme.spacingM : root.dotSize
                    height: root.pillHeight
                    radius: Theme.fullRadius(width, height)
                    clip: true
                    color: active ? Theme.selectedContainer : Theme.withAlpha(Theme.onSurface, hovered ? 0.16 : 0.08)

                    Behavior on width {
                        enabled: !Theme.reduceMotion
                        NumberAnimation {
                            duration: Theme.shortDuration
                            easing.type: Easing.OutCubic
                        }
                    }

                    StyledText {
                        id: desktopLabelText
                        anchors.centerIn: parent
                        text: desktopPill.title
                        visible: desktopPill.expanded
                        opacity: desktopPill.expanded ? 1 : 0
                        font.pixelSize: root.textSize
                        font.weight: desktopPill.active ? Theme.fontWeightMedium : Font.Normal
                        color: desktopPill.active ? Theme.onSelectedContainer : Theme.widgetTextColor
                        maximumLineCount: 1
                    }

                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: desktopPill.radius
                        stateColor: desktopPill.active ? Theme.onSelectedContainer : Theme.surfaceText
                        tooltipText: root.desktopDisplayName(desktopPill.modelData)
                        onClicked: KWinService.switchToDesktop(desktopPill.modelData.id, root.screenName)
                        onContainsMouseChanged: {
                            if (containsMouse)
                                root._hoveredDesktopId = desktopPill.modelData.id;
                            else if (root._hoveredDesktopId === desktopPill.modelData.id)
                                root._hoveredDesktopId = "";
                        }
                    }
                }
            }
        }
    }

    Component {
        id: workspacesVerticalPill

        Column {
            spacing: Theme.spacingXXS

            DIcon {
                visible: root.desktopList.length === 0
                name: "desktop_windows"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.horizontalCenter: parent.horizontalCenter
            }

            Repeater {
                model: root.desktopList

                delegate: Rectangle {
                    id: desktopBadge

                    required property var modelData
                    readonly property bool active: modelData.active === true
                    readonly property bool labeled: root.showWorkspaceNames || active
                    readonly property real badgeSize: Math.max(root.dotSize + 4, root.textSize + 6)

                    width: labeled ? badgeSize : root.dotSize
                    height: width
                    radius: Theme.fullRadius(width, height)
                    color: active ? Theme.selectedContainer : Theme.withAlpha(Theme.onSurface, 0.08)

                    Behavior on width {
                        enabled: !Theme.reduceMotion
                        NumberAnimation {
                            duration: Theme.shortDuration
                            easing.type: Easing.OutCubic
                        }
                    }

                    StyledText {
                        anchors.centerIn: parent
                        visible: desktopBadge.labeled
                        text: String(desktopBadge.modelData.number)
                        font.pixelSize: Math.min(root.textSize, desktopBadge.badgeSize - 4)
                        font.weight: desktopBadge.active ? Theme.fontWeightMedium : Font.Normal
                        color: desktopBadge.active ? Theme.onSelectedContainer : Theme.widgetTextColor
                    }

                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: desktopBadge.radius
                        stateColor: desktopBadge.active ? Theme.onSelectedContainer : Theme.surfaceText
                        tooltipText: root.desktopDisplayName(desktopBadge.modelData)
                        onClicked: KWinService.switchToDesktop(desktopBadge.modelData.id, root.screenName)
                    }
                }
            }
        }
    }

    Component {
        id: focusedHorizontalPill

        Row {
            spacing: Theme.spacingXS

            KWinAppIcon {
                iconSize: root.iconSize
                source: root.focusedIcon
                fallbackIcon: "desktop_windows"
                anchors.verticalCenter: parent.verticalCenter
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.focusedAppName || I18n.trFor("kwinSupport", "No focused window")
                font.pixelSize: root.textSize
                font.weight: Theme.fontWeightMedium
                color: root.activeWindow ? Theme.widgetTextColor : Theme.surfaceVariantText
                maximumLineCount: 1
                elide: Text.ElideRight
                width: Math.min(implicitWidth, 140)
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.focusedTitle.length > 0 && root.focusedTitle !== root.focusedAppName
                text: root.focusedTitle
                font.pixelSize: root.textSize
                color: Theme.surfaceVariantText
                maximumLineCount: 1
                elide: Text.ElideRight
                width: Math.min(implicitWidth, 160)
            }
        }
    }

    Component {
        id: focusedVerticalPill

        KWinAppIcon {
            iconSize: root.iconSize
            source: root.focusedIcon
            fallbackIcon: "desktop_windows"
        }
    }

    Component {
        id: windowsHorizontalPill

        Row {
            spacing: Theme.spacingXXS

            DIcon {
                visible: root.windowList.length === 0
                name: "desktop_windows"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.verticalCenter: parent.verticalCenter
            }

            Repeater {
                model: root.windowList

                delegate: Rectangle {
                    id: windowCell

                    required property var modelData
                    readonly property bool active: modelData.active === true

                    width: root.windowCellSize
                    height: root.windowCellSize
                    radius: Theme.fullRadius(width, height)
                    color: active ? Theme.selectedContainer : "transparent"
                    opacity: modelData.minimized ? 0.55 : 1

                    KWinAppIcon {
                        anchors.centerIn: parent
                        iconSize: Math.min(root.iconSize, root.windowCellSize - Theme.spacingXS * 2)
                        source: root.iconForWindow(windowCell.modelData)
                        fallbackIcon: "application-x-executable"
                        fallbackColor: active ? Theme.onSelectedContainer : Theme.widgetIconColor
                    }

                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: windowCell.radius
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        stateColor: windowCell.active ? Theme.onSelectedContainer : Theme.surfaceText
                        tooltipText: root.windowDisplayTitle(windowCell.modelData)
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton)
                                KWinService.closeWindow(windowCell.modelData.id);
                            else
                                KWinService.toggleWindow(windowCell.modelData.id);
                        }
                    }
                }
            }
        }
    }

    Component {
        id: windowsVerticalPill

        Column {
            spacing: Theme.spacingXXS

            DIcon {
                visible: root.windowList.length === 0
                name: "desktop_windows"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.horizontalCenter: parent.horizontalCenter
            }

            Repeater {
                model: root.windowList

                delegate: Rectangle {
                    id: verticalWindowCell

                    required property var modelData
                    readonly property bool active: modelData.active === true

                    width: root.windowCellSize
                    height: root.windowCellSize
                    radius: Theme.fullRadius(width, height)
                    color: active ? Theme.selectedContainer : "transparent"
                    opacity: modelData.minimized ? 0.55 : 1

                    KWinAppIcon {
                        anchors.centerIn: parent
                        iconSize: Math.min(root.iconSize, root.windowCellSize - Theme.spacingXS * 2)
                        source: root.iconForWindow(verticalWindowCell.modelData)
                        fallbackIcon: "application-x-executable"
                        fallbackColor: active ? Theme.onSelectedContainer : Theme.widgetIconColor
                    }

                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: verticalWindowCell.radius
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        stateColor: verticalWindowCell.active ? Theme.onSelectedContainer : Theme.surfaceText
                        tooltipText: root.windowDisplayTitle(verticalWindowCell.modelData)
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton)
                                KWinService.closeWindow(verticalWindowCell.modelData.id);
                            else
                                KWinService.toggleWindow(verticalWindowCell.modelData.id);
                        }
                    }
                }
            }
        }
    }

    popoutWidth: 400

    popoutContent: Component {
        PopoutComponent {
            id: popout

            readonly property string desktopHeading: root.mode === "workspaces" ? I18n.trFor("kwinSupport", "Workspaces") : I18n.trFor("kwinSupport", "Focused window")
            readonly property bool hasWindows: root.popupWindows.length > 0
            readonly property string windowHeading: root.mode === "workspaces" ? I18n.trFor("kwinSupport", "Windows on this workspace") : I18n.trFor("kwinSupport", "Open windows")

            spacing: Theme.spacingS
            headerText: I18n.trFor("kwinSupport", "KWin")
            detailsText: !KWinService.bridgeReady ? (KWinService.statusError || I18n.trFor("kwinSupport", "Waiting for the KWin bridge…")) : ""
            headerActions: root.mode === "workspaces" && KWinService.bridgeReady ? addDesktopAction : null

            Rectangle {
                visible: !KWinService.bridgeReady
                width: parent.width
                height: visible ? Theme.spacingXS : 0
                color: "transparent"
            }

            DTextField {
                id: renameField

                visible: root._renamingId !== ""
                width: parent.width
                placeholderText: I18n.trFor("kwinSupport", "Desktop name")
                text: root._renameText
                onVisibleChanged: {
                    if (!visible)
                        return;
                    text = root._renameText;
                    Qt.callLater(() => renameField.forceActiveFocus());
                }
                onTextEdited: root._renameText = text
                onAccepted: root.commitRename()
                Keys.onEscapePressed: root.cancelRename()
            }

            Row {
                visible: root._renamingId !== ""
                width: parent.width
                spacing: Theme.spacingS

                DButton {
                    text: I18n.trFor("kwinSupport", "Save")
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: root.commitRename()
                }

                DButton {
                    text: I18n.trFor("kwinSupport", "Cancel")
                    variant: "text"
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: root.cancelRename()
                }
            }

            StyledText {
                visible: root.mode === "workspaces" && KWinService.bridgeReady
                text: popout.desktopHeading
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
                color: Theme.surfaceVariantText
            }

            DListView {
                id: desktopView

                visible: root.mode === "workspaces" && root.desktopList.length > 0
                width: parent.width
                height: visible ? Math.min(root.desktopList.length, 5) * root.popoutRowHeight : 0
                model: root.desktopList
                clip: true

                delegate: Rectangle {
                    id: desktopRow

                    required property var modelData
                    readonly property bool active: modelData.active === true

                    width: desktopView.width
                    height: root.popoutRowHeight
                    color: "transparent"

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: Theme.spacingXXS
                        anchors.bottomMargin: Theme.spacingXXS
                        radius: Theme.cornerRadiusS
                        color: desktopRow.active ? Theme.selectedContainer : Theme.chipSurface
                    }

                    StateLayer {
                        anchors.fill: parent
                        anchors.topMargin: Theme.spacingXXS
                        anchors.bottomMargin: Theme.spacingXXS
                        cornerRadius: Theme.cornerRadiusS
                        stateColor: desktopRow.active ? Theme.onSelectedContainer : Theme.surfaceText
                        onClicked: KWinService.switchToDesktop(desktopRow.modelData.id, root.screenName)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spacingM
                        anchors.rightMargin: Theme.spacingXS
                        spacing: Theme.spacingS

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            Layout.preferredWidth: Theme.spacingS
                            Layout.preferredHeight: Theme.spacingS
                            radius: Theme.fullRadius(width, height)
                            color: desktopRow.active ? Theme.primary : Theme.outline
                        }

                        Column {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: Theme.spacingXXS

                            StyledText {
                                width: parent.width
                                text: root.desktopDisplayName(desktopRow.modelData)
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: desktopRow.active ? Theme.fontWeightMedium : Font.Normal
                                color: desktopRow.active ? Theme.onSelectedContainer : Theme.surfaceText
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }

                            StyledText {
                                visible: text.length > 0
                                width: parent.width
                                text: desktopRow.modelData.name ? I18n.trFor("kwinSupport", "Desktop %1").arg(desktopRow.modelData.number) : ""
                                font.pixelSize: Theme.fontSizeSmall
                                color: desktopRow.active ? Theme.onSelectedContainer : Theme.surfaceVariantText
                                opacity: 0.8
                                elide: Text.ElideRight
                            }
                        }

                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: Theme.spacingXXS

                            DIcon {
                                name: "window"
                                size: Theme.iconSizeSmall
                                color: desktopRow.active ? Theme.onSelectedContainer : Theme.surfaceVariantText
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            StyledText {
                                text: String(root.windowCountForDesktop(desktopRow.modelData.id))
                                font.pixelSize: Theme.fontSizeSmall
                                color: desktopRow.active ? Theme.onSelectedContainer : Theme.surfaceVariantText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        KWinRowIconButton {
                            Layout.alignment: Qt.AlignVCenter
                            iconName: "edit"
                            tooltip: I18n.trFor("kwinSupport", "Rename desktop")
                            onClicked: root.beginRename(desktopRow.modelData)
                        }

                        KWinRowIconButton {
                            Layout.alignment: Qt.AlignVCenter
                            visible: root.desktopList.length > 1
                            iconName: "delete"
                            danger: true
                            tooltip: I18n.trFor("kwinSupport", "Remove desktop")
                            onClicked: KWinService.removeDesktop(desktopRow.modelData.id)
                        }
                    }
                }
            }

            StyledText {
                visible: root.mode === "workspaces" && KWinService.bridgeReady && root.desktopList.length === 0
                width: parent.width
                text: I18n.trFor("kwinSupport", "No workspaces reported yet.")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }

            StyledText {
                visible: KWinService.bridgeReady && (root.mode !== "workspaces" || root.popupWindows.length > 0)
                text: popout.windowHeading
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
                color: Theme.surfaceVariantText
                topPadding: root.mode === "workspaces" ? Theme.spacingS : 0
            }

            DListView {
                id: windowView

                visible: KWinService.bridgeReady && root.popupWindows.length > 0
                width: parent.width
                height: visible ? Math.min(root.popupWindows.length, 6) * 48 : 0
                model: root.popupWindows
                clip: true

                delegate: Rectangle {
                    id: windowRow

                    required property var modelData
                    readonly property bool active: modelData.active === true

                    width: windowView.width
                    height: 48
                    color: "transparent"

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: Theme.spacingXXS
                        anchors.bottomMargin: Theme.spacingXXS
                        radius: Theme.cornerRadiusS
                        color: windowRow.active ? Theme.selectedContainer : Theme.chipSurface
                    }

                    StateLayer {
                        anchors.fill: parent
                        anchors.topMargin: Theme.spacingXXS
                        anchors.bottomMargin: Theme.spacingXXS
                        cornerRadius: Theme.cornerRadiusS
                        stateColor: windowRow.active ? Theme.onSelectedContainer : Theme.surfaceText
                        onClicked: {
                            KWinService.activateWindow(windowRow.modelData.id);
                            root.closePopout();
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spacingS
                        anchors.rightMargin: Theme.spacingXS
                        spacing: Theme.spacingS

                        KWinAppIcon {
                            Layout.alignment: Qt.AlignVCenter
                            iconSize: Theme.iconSizeMedium
                            source: root.iconForWindow(windowRow.modelData)
                            fallbackIcon: "application-x-executable"
                            fallbackColor: windowRow.active ? Theme.onSelectedContainer : Theme.surfaceVariantText
                        }

                        Column {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: Theme.spacingXXS

                            StyledText {
                                width: parent.width
                                text: root.windowDisplayTitle(windowRow.modelData)
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: windowRow.active ? Theme.fontWeightMedium : Font.Normal
                                color: windowRow.active ? Theme.onSelectedContainer : Theme.surfaceText
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }

                            StyledText {
                                width: parent.width
                                text: root.windowSubtitle(windowRow.modelData)
                                font.pixelSize: Theme.fontSizeSmall
                                color: windowRow.active ? Theme.onSelectedContainer : Theme.surfaceVariantText
                                opacity: 0.85
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }
                        }

                        KWinRowIconButton {
                            Layout.alignment: Qt.AlignVCenter
                            visible: windowRow.modelData.minimizable
                            iconName: windowRow.modelData.minimized ? "open_in_full" : "minimize"
                            tooltip: windowRow.modelData.minimized ? I18n.trFor("kwinSupport", "Restore") : I18n.trFor("kwinSupport", "Minimize")
                            onClicked: {
                                if (windowRow.modelData.minimized)
                                    KWinService.activateWindow(windowRow.modelData.id);
                                else
                                    KWinService.minimizeWindow(windowRow.modelData.id, true);
                            }
                        }

                        KWinRowIconButton {
                            Layout.alignment: Qt.AlignVCenter
                            iconName: "close"
                            danger: true
                            tooltip: I18n.trFor("kwinSupport", "Close Window")
                            onClicked: KWinService.closeWindow(windowRow.modelData.id)
                        }
                    }
                }
            }

            StyledText {
                visible: KWinService.bridgeReady && root.mode === "workspaces" && root.popupWindows.length === 0
                width: parent.width
                text: I18n.trFor("kwinSupport", "No windows on this workspace.")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }

            StyledText {
                visible: KWinService.bridgeReady && root.mode !== "workspaces" && root.popupWindows.length === 0
                width: parent.width
                text: I18n.trFor("kwinSupport", "No open windows.")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }
        }
    }
}
