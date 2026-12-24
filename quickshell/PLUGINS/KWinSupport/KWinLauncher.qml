import QtQuick
import Quickshell
import qs.Common
import qs.Services
import "KWinModel.js" as KWinModel

Item {
    id: root

    property var pluginService: null
    property string pluginId: "kwinSupport"
    property string trigger: "!"
    property int windowsRevision: KWinService.windowsRevision
    property int desktopRevision: KWinService.desktopRevision

    signal itemsChanged

    Component.onCompleted: {
        if (pluginService)
            trigger = pluginService.loadPluginData(pluginId, "trigger", "!");
    }

    onWindowsRevisionChanged: requestUpdate()
    onDesktopRevisionChanged: requestUpdate()

    Connections {
        target: root.pluginService

        function onPluginDataChanged(changedId) {
            if (changedId !== root.pluginId)
                return;
            root.trigger = root.pluginService.loadPluginData(root.pluginId, "trigger", "!");
            root.requestUpdate();
        }
    }

    function requestUpdate() {
        if (pluginService && typeof pluginService.requestLauncherUpdate === "function")
            pluginService.requestLauncherUpdate(pluginId);
        itemsChanged();
    }

    function desktopDisplayName(desktop) {
        if (!desktop)
            return "";
        return desktop.name || I18n.trFor("kwinSupport", "Desktop %1").arg(desktop.number);
    }

    function windowDisplayTitle(win) {
        if (!win)
            return "";
        return win.title || KWinModel.windowAppLabel(win) || I18n.trFor("kwinSupport", "Untitled");
    }

    function windowDesktopLabel(win, desktops) {
        if (!win)
            return "";
        if (win.onAllDesktops)
            return I18n.trFor("kwinSupport", "All desktops");
        const names = [];
        for (const desktopId of win.desktops || []) {
            const desktop = (desktops || []).find(entry => entry.id === desktopId);
            names.push(desktop ? desktopDisplayName(desktop) : desktopId);
        }
        return names.join(", ");
    }

    function getItems(query) {
        if (!KWinService.bridgeReady)
            return [];

        const desktops = KWinService.desktops;
        const matches = KWinModel.queryWindows(KWinService.windows, query || "", desktops);
        const items = [];

        for (const win of matches) {
            const appId = KWinModel.windowAppLabel(win);
            const desktopEntry = appId ? DesktopEntries.heuristicLookup(Paths.moddedAppId(appId)) : null;
            const iconPath = Paths.getAppIcon(appId, desktopEntry) || Quickshell.iconPath("application-x-executable", "image-missing");
            const appName = appId ? Paths.getAppName(appId, desktopEntry) : "";
            const title = windowDisplayTitle(win);
            const desktopLabel = windowDesktopLabel(win, desktops);
            const details = [];
            if (appName && appName !== title)
                details.push(appName);
            if (desktopLabel)
                details.push(desktopLabel);
            if (win.minimized)
                details.push(I18n.trFor("kwinSupport", "Minimized"));

            items.push({
                "id": "kwin-window-" + win.id,
                "name": title,
                "icon": iconPath,
                "comment": details.join(" • "),
                "action": "focus:" + win.id,
                "categories": [I18n.trFor("kwinSupport", "KWin Windows")],
                "keywords": [appId, appName, desktopLabel],
                "kwinWindowId": win.id,
                "_isFocused": win.active
            });
        }
        return items;
    }

    function executeItem(item) {
        if (!item)
            return;
        let windowId = item.kwinWindowId || "";
        if (!windowId && typeof item.action === "string" && item.action.startsWith("focus:"))
            windowId = item.action.substring(6);
        if (!windowId)
            return;
        KWinService.activateWindow(windowId);
    }

    function getContextMenuActions(item) {
        const win = item ? KWinService.windowById(item.kwinWindowId || "") : null;
        if (!win)
            return [];

        const actions = [];
        if (win.minimizable) {
            actions.push({
                "icon": win.minimized ? "open_in_full" : "minimize",
                "text": win.minimized ? I18n.trFor("kwinSupport", "Restore") : I18n.trFor("kwinSupport", "Minimize"),
                "action": () => {
                    if (win.minimized)
                        KWinService.activateWindow(win.id);
                    else
                        KWinService.minimizeWindow(win.id, true);
                }
            });
        }
        if (win.maximizable) {
            actions.push({
                "icon": win.maximized ? "fullscreen_exit" : "fullscreen",
                "text": win.maximized ? I18n.trFor("kwinSupport", "Unmaximize") : I18n.trFor("kwinSupport", "Maximize"),
                "action": () => KWinService.toggleMaximizeWindow(win.id)
            });
        }
        actions.push({
            "icon": win.fullscreen ? "close_fullscreen" : "open_in_full",
            "text": win.fullscreen ? I18n.trFor("kwinSupport", "Leave Fullscreen") : I18n.trFor("kwinSupport", "Fullscreen"),
            "action": () => KWinService.toggleFullscreenWindow(win.id)
        });
        actions.push({
            "icon": "close",
            "text": I18n.trFor("kwinSupport", "Close Window"),
            "action": () => KWinService.closeWindow(win.id)
        });
        return actions;
    }
}
