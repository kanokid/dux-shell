pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "KWinModel.js" as KWinModel

Singleton {
    id: root
    readonly property var log: Log.scoped("KWinService")

    readonly property string pluginId: "kwinSupport"
    readonly property string busName: "dev.duxlabs.KWinBridge"
    readonly property string objectPath: "/dev/duxlabs/KWinBridge"
    readonly property string interfaceName: "dev.duxlabs.KWinBridge"

    readonly property string pluginDirectory: PluginService.getPluginPath(pluginId)
    readonly property string bridgeScriptPath: pluginDirectory ? pluginDirectory + "/bridge/kwin_bridge.py" : ""
    readonly property string runtimeDirectory: {
        const explicit = Quickshell.env("DMS_KWIN_STATE_DIR") || "";
        if (explicit)
            return explicit;
        const runtime = Quickshell.env("XDG_RUNTIME_DIR") || "";
        return runtime ? runtime + "/dms-kwin-support" : "";
    }
    readonly property string statePath: runtimeDirectory ? runtimeDirectory + "/state.json" : ""

    property var pluginSettings: SettingsData.getPluginSettingsForPlugin(pluginId)
    readonly property bool syncStockWidgets: pluginSettings.syncStockWidgets !== false
    readonly property bool wrapDesktops: pluginSettings.wrapDesktops !== false

    property bool _wanted: false
    property var snapshot: KWinModel.normalizeSnapshot(null)
    property var desktops: []
    property var windows: []
    property var outputs: []
    property var currentDesktops: ({})
    property string activeWindowId: ""
    property string cursorOutput: ""
    property string activeOutput: ""
    property int desktopRevision: 0
    property int windowsRevision: 0
    property string _lastStateText: ""
    property string _desktopSignature: ""
    property string _outputSignature: ""
    property string _currentDesktopsSignature: ""
    property string _windowsSignature: ""
    property string bridgeError: ""
    property string _exitError: ""
    property int _restartDelay: 1000
    property double _processStartedAt: 0
    property bool _awaitingFirstState: false
    property int _startupPollAttempts: 0

    readonly property bool bridgeRunning: bridgeProcess.running
    readonly property bool bridgeReady: bridgeRunning && snapshot.bridge.scriptLoaded && snapshot.bridge.pid > 0 && Number(bridgeProcess.processId) === snapshot.bridge.pid
    readonly property string statusError: bridgeError || _exitError
    readonly property string focusedOutput: cursorOutput || activeOutput || (outputs.length > 0 ? outputs[0].name : "")
    readonly property var activeWindow: {
        if (activeWindowId) {
            const active = windows.find(win => win.id === activeWindowId);
            if (active)
                return active;
        }
        return windows.find(win => win.active) ?? null;
    }

    property bool _stockToplevelsApplied: false
    property var _stockToplevels: []
    property string _stockSignature: ""

    signal stateChanged
    signal readyChanged

    onBridgeReadyChanged: {
        _applyStockToplevels();
        readyChanged();
    }
    onSyncStockWidgetsChanged: _applyStockToplevels()

    Connections {
        target: CompositorService
        function onIsKwinChanged() {
            if (root.isKwin && root._wanted)
                root.start();
            else if (!root.isKwin)
                root.stop();
        }
        function onToplevelsChanged() {
            root._applyStockToplevels();
        }
    }

    FileView {
        id: stateFile
        path: root._wanted ? root.statePath : ""
        watchChanges: root._wanted && root.statePath !== ""
        printErrors: false

        onFileChanged: reload()
        onLoaded: {
            root._awaitingFirstState = false;
            root._ingestState(text());
        }
        onLoadFailed: err => {
            if (err !== FileViewError.FileNotFound)
                root.log.debug("state file load failed:", err);
            if (err === FileViewError.FileNotFound && (root._lastStateText !== "" || root.snapshot.bridge.pid > 0))
                root._clearSnapshot();
        }
    }

    // The bridge creates the state directory, which may not exist when the watcher is first set up.
    Timer {
        id: startupStateTimer
        interval: 25
        repeat: true
        running: root._wanted && root.bridgeRunning && root._awaitingFirstState && root._startupPollAttempts < 60
        onTriggered: {
            root._startupPollAttempts++;
            stateFile.reload();
        }
    }

    Process {
        id: bridgeProcess
        running: false

        environment: ({
                "DMS_KWIN_STATE_DIR": root.runtimeDirectory,
                "PYTHONDONTWRITEBYTECODE": "1"
            })

        stderr: SplitParser {
            onRead: line => {
                if (line.length > 0)
                    root.log.debug("bridge:", line);
            }
        }

        onRunningChanged: {
            if (running) {
                root._processStartedAt = Date.now();
                root._exitError = "";
                if (root._awaitingFirstState)
                    stateFile.reload();
                return;
            }
            // FailedToStart emits runningChanged without exited, so schedule the retry here.
            if (!root._wanted || restartTimer.running)
                return;
            root._exitError = root._exitError || "KWin bridge did not start";
            root.log.warn("KWin bridge is not running; retrying");
            root._restartDelay = Math.min(root._restartDelay * 2, 10000);
            restartTimer.interval = root._restartDelay;
            restartTimer.restart();
        }

        onExited: exitCode => {
            if (!root._wanted)
                return;
            root._exitError = "Bridge exited with code " + exitCode;
            root.log.warn("KWin bridge exited with code", exitCode);
            if (Date.now() - root._processStartedAt > 5000)
                root._restartDelay = 1000;
            else
                root._restartDelay = Math.min(root._restartDelay * 2, 10000);
            restartTimer.interval = root._restartDelay;
            restartTimer.restart();
        }
    }

    Timer {
        id: restartTimer
        repeat: false
        onTriggered: root._startBridge()
    }

    function start() {
        _wanted = true;
        if (!CompositorService.isKwin)
            return;
        _startBridge();
    }

    function stop() {
        _wanted = false;
        _awaitingFirstState = false;
        _startupPollAttempts = 0;
        restartTimer.stop();
        if (bridgeProcess.running)
            bridgeProcess.running = false;
        _clearSnapshot();
        _clearStockToplevels();
        bridgeError = "";
        _exitError = "";
        _lastStateText = "";
    }

    function _startBridge() {
        if (!_wanted || bridgeProcess.running)
            return;
        if (!CompositorService.isKwin) {
            bridgeError = "KWin is not the active compositor";
            return;
        }
        if (!runtimeDirectory) {
            bridgeError = "XDG_RUNTIME_DIR is not set";
            return;
        }
        if (!bridgeScriptPath) {
            bridgeError = "Bridge script path is unavailable";
            return;
        }
        bridgeError = "";
        _exitError = "";
        _awaitingFirstState = true;
        _startupPollAttempts = 0;
        bridgeProcess.command = ["python3", bridgeScriptPath, "daemon"];
        bridgeProcess.running = true;
        log.info("starting KWin bridge");
    }

    function _windowStateSignature(list) {
        const parts = [];
        for (const win of list) {
            parts.push([
                win.id,
                win.appId,
                win.resourceClass,
                win.resourceName,
                win.desktopFile,
                win.title,
                win.pid,
                win.output,
                win.desktops.join(","),
                win.onAllDesktops ? 1 : 0,
                win.active ? 1 : 0,
                win.minimized ? 1 : 0,
                win.minimizable ? 1 : 0,
                win.maximized ? 1 : 0,
                win.maximizable ? 1 : 0,
                win.fullscreen ? 1 : 0,
                win.keepAbove ? 1 : 0,
                win.keepBelow ? 1 : 0,
                win.skipTaskbar ? 1 : 0,
                win.skipSwitcher ? 1 : 0,
                win.demandsAttention ? 1 : 0
            ].join("\u001f"));
        }
        return parts.join("\u001e");
    }

    function _clearSnapshot() {
        _lastStateText = "";
        _desktopSignature = "";
        _outputSignature = "";
        _currentDesktopsSignature = "";
        _windowsSignature = "";
        snapshot = KWinModel.normalizeSnapshot(null);
        desktops = [];
        windows = [];
        outputs = [];
        currentDesktops = ({});
        activeWindowId = "";
        cursorOutput = "";
        activeOutput = "";
        bridgeError = "";
        desktopRevision++;
        windowsRevision++;
        _applyStockToplevels();
    }

    function _ingestState(raw) {
        if (!raw || raw.length === 0) {
            _clearSnapshot();
            return;
        }
        if (raw === _lastStateText)
            return;
        _lastStateText = raw;
        let parsed;
        try {
            parsed = JSON.parse(raw);
        } catch (e) {
            log.warn("failed to parse KWin state:", e);
            return;
        }

        const next = KWinModel.normalizeSnapshot(parsed);
        snapshot = next;
        bridgeError = next.bridge.error || "";

        const desktopSignature = JSON.stringify(next.desktops);
        if (desktopSignature !== _desktopSignature) {
            _desktopSignature = desktopSignature;
            desktops = next.desktops;
            desktopRevision++;
        }

        const outputSignature = JSON.stringify(next.outputs);
        if (outputSignature !== _outputSignature) {
            _outputSignature = outputSignature;
            outputs = next.outputs;
        }

        const currentMap = {};
        for (const output of next.outputs) {
            if (output.currentDesktop)
                currentMap[output.name] = output.currentDesktop;
        }
        currentMap[""] = next.currentDesktop || (next.desktops.length > 0 ? next.desktops[0].id : "");
        const currentSignature = JSON.stringify(currentMap);
        if (currentSignature !== _currentDesktopsSignature) {
            _currentDesktopsSignature = currentSignature;
            currentDesktops = currentMap;
            desktopRevision++;
        }

        if ((next.cursorOutput || "") !== cursorOutput)
            cursorOutput = next.cursorOutput || "";
        if ((next.activeOutput || "") !== activeOutput)
            activeOutput = next.activeOutput || "";
        if ((next.activeWindowId || "") !== activeWindowId)
            activeWindowId = next.activeWindowId || "";

        const windowSignature = _windowStateSignature(next.windows);
        if (windowSignature !== _windowsSignature) {
            _windowsSignature = windowSignature;
            windows = next.windows;
            windowsRevision++;
        }

        _applyStockToplevels();
        stateChanged();
    }

    function _bridgeCall(method, args) {
        if (!DMSService.isConnected) {
            log.warn("cannot call", method, "without a DMS connection");
            return;
        }
        DMSService.dbusCall("session", busName, objectPath, interfaceName, method, args || [], response => {
            if (response.error)
                log.warn("bridge call", method, "failed:", response.error);
        });
    }

    function refresh() {
        if (!bridgeRunning)
            return;
        _bridgeCall("Refresh", []);
    }

    function desktopName(desktop) {
        if (!desktop)
            return "";
        return desktop.name || I18n.trFor("kwinSupport", "Desktop %1").arg(desktop.number);
    }

    function currentDesktopForScreen(screenName) {
        const key = screenName || "";
        if (currentDesktops[key])
            return currentDesktops[key];
        return currentDesktops[""] || (desktops.length > 0 ? desktops[0].id : "");
    }

    function desktopsForScreen(screenName) {
        const currentId = currentDesktopForScreen(screenName);
        const result = [];
        for (const desktop of desktops) {
            result.push({
                "id": desktop.id,
                "name": desktop.name,
                "number": desktop.number,
                "position": desktop.position,
                "active": desktop.id === currentId
            });
        }
        return result;
    }

    function windowsOnDesktop(desktopId) {
        return KWinModel.windowsOnDesktop(windows, desktopId);
    }

    function windowsForOutput(outputName) {
        return KWinModel.windowsForOutput(windows, outputName);
    }

    function windowById(windowId) {
        return windows.find(win => win.id === windowId) ?? null;
    }

    function desktopById(desktopId) {
        return desktops.find(desktop => desktop.id === desktopId) ?? null;
    }

    function switchToDesktop(desktopId, screenName) {
        if (!desktopId)
            return;
        _bridgeCall("SwitchDesktop", [desktopId, screenName || ""]);
    }

    function stepDesktop(screenName, direction) {
        const list = desktopsForScreen(screenName);
        const current = currentDesktopForScreen(screenName);
        const next = KWinModel.stepDesktop(list, current, direction, wrapDesktops);
        if (next)
            switchToDesktop(next.id, screenName);
    }

    function createDesktop(name) {
        _bridgeCall("CreateDesktop", [name || ""]);
    }

    function renameDesktop(desktopId, name) {
        if (!desktopId)
            return;
        _bridgeCall("RenameDesktop", [desktopId, name || ""]);
    }

    function removeDesktop(desktopId) {
        if (!desktopId || desktops.length <= 1)
            return;
        _bridgeCall("RemoveDesktop", [desktopId]);
    }

    function activateWindow(windowId) {
        if (!windowId)
            return;
        _bridgeCall("ActivateWindow", [windowId]);
    }

    function minimizeWindow(windowId, minimized) {
        if (!windowId)
            return;
        _bridgeCall("MinimizeWindow", [windowId, minimized === true]);
    }

    function toggleWindow(windowId) {
        const win = windowById(windowId);
        if (!win)
            return;
        if (win.minimized || !win.active) {
            activateWindow(windowId);
            return;
        }
        if (win.minimizable)
            minimizeWindow(windowId, true);
        else
            activateWindow(windowId);
    }

    function maximizeWindow(windowId, maximized) {
        if (!windowId)
            return;
        _bridgeCall("MaximizeWindow", [windowId, maximized === true]);
    }

    function toggleMaximizeWindow(windowId) {
        const win = windowById(windowId);
        if (!win || !win.maximizable)
            return;
        maximizeWindow(windowId, !win.maximized);
    }

    function fullscreenWindow(windowId, fullscreen) {
        if (!windowId)
            return;
        _bridgeCall("FullscreenWindow", [windowId, fullscreen === true]);
    }

    function toggleFullscreenWindow(windowId) {
        const win = windowById(windowId);
        if (!win)
            return;
        fullscreenWindow(windowId, !win.fullscreen);
    }

    function closeWindow(windowId) {
        if (!windowId)
            return;
        _bridgeCall("CloseWindow", [windowId]);
    }

    function moveWindowToDesktop(windowId, desktopId) {
        if (!windowId || !desktopId)
            return;
        _bridgeCall("MoveWindowToDesktop", [windowId, desktopId]);
    }

    function moveWindowToOutput(windowId, outputName) {
        if (!windowId || !outputName)
            return;
        _bridgeCall("MoveWindowToOutput", [windowId, outputName]);
    }

    function setWindowOnAllDesktops(windowId, onAll) {
        if (!windowId)
            return;
        _bridgeCall("SetWindowOnAllDesktops", [windowId, onAll === true]);
    }

    function _stockToplevelActions() {
        return {
            "activate": windowId => root.activateWindow(windowId),
            "close": windowId => root.closeWindow(windowId),
            "setMinimized": (windowId, value) => root.minimizeWindow(windowId, value),
            "setMaximized": (windowId, value) => root.maximizeWindow(windowId, value),
            "setFullscreen": (windowId, value) => root.fullscreenWindow(windowId, value)
        };
    }

    function _sortedToplevelSignature(windows) {
        const parts = [];
        for (const win of windows) {
            parts.push([
                win.id,
                win.appId,
                win.title,
                win.pid,
                win.output,
                win.desktops.join(","),
                win.onAllDesktops ? 1 : 0,
                win.active ? 1 : 0,
                win.minimized ? 1 : 0,
                win.maximized ? 1 : 0,
                win.fullscreen ? 1 : 0,
                win.skipSwitcher ? 1 : 0,
                win.skipTaskbar ? 1 : 0
            ].join("\u001f"));
        }
        return parts.join("\u001e");
    }

    function _emitToplevelsChanged() {
        try {
            if (typeof CompositorService.toplevelsChanged === "function") {
                CompositorService.toplevelsChanged();
                return;
            }
        } catch (e) {
        }
        try {
            CompositorService.windowStateRevision = CompositorService.windowStateRevision + 1;
        } catch (e) {
        }
    }

    function _clearStockToplevels() {
        if (!_stockToplevelsApplied)
            return;
        _stockToplevelsApplied = false;
        _stockToplevels = [];
        _stockSignature = "";
        if (!CompositorService.isKwin)
            return;
        try {
            CompositorService.sortedToplevels = [];
        } catch (e) {
            log.debug("could not clear stock toplevels:", e);
        }
        _emitToplevelsChanged();
    }

    function _applyStockToplevels() {
        const active = _wanted && syncStockWidgets && CompositorService.isKwin && bridgeReady;
        if (!active) {
            _clearStockToplevels();
            return;
        }
        const signature = _sortedToplevelSignature(windows);
        if (_stockToplevelsApplied && signature === _stockSignature && CompositorService.sortedToplevels === _stockToplevels)
            return;
        _stockSignature = signature;
        _stockToplevels = KWinModel.makeStockToplevels(windows, _stockToplevelActions(), Quickshell.screens, activeWindowId);
        _stockToplevelsApplied = true;
        try {
            CompositorService.sortedToplevels = _stockToplevels;
        } catch (e) {
            log.warn("failed to sync windows into stock widgets:", e);
            _stockToplevelsApplied = false;
            return;
        }
        _emitToplevelsChanged();
    }
}
