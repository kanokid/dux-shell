// DMS KWin Support: runs inside KWin's scripting engine and pushes a JSON
// snapshot of windows, desktops and outputs to the session-bus bridge.
const DMS_KWIN_BUS = "dev.duxlabs.KWinBridge";
const DMS_KWIN_PATH = "/dev/duxlabs/KWinBridge";
const DMS_KWIN_IFACE = "dev.duxlabs.KWinBridge";

var wiredWindows = {};
var wiredDesktops = {};
var pushTimer = null;
var lastSnapshot = "";
var lastCursorOutput = "";

function safeCall(fn, fallback) {
    try {
        return fn();
    } catch (e) {
        return fallback;
    }
}

function idOf(value) {
    if (value === undefined || value === null)
        return "";
    return String(value);
}

function desktopIdOf(desktop) {
    if (!desktop)
        return "";
    return idOf(desktop.id);
}

function windowIdOf(window) {
    if (!window)
        return "";
    return idOf(window.internalId);
}

function kwinWindows() {
    var list = safeCall(function() {
        if (typeof workspace.windowList === "function")
            return workspace.windowList();
        if (typeof workspace.clientList === "function")
            return workspace.clientList();
        return [];
    }, []);
    return list || [];
}

function kwinDesktops() {
    var list = safeCall(function() {
        return workspace.desktops;
    }, []);
    return list || [];
}

function cleanAppId(window) {
    var id = String(window.resourceClass || "");
    if (!id)
        id = String(window.desktopFileName || "");
    if (id.indexOf("/") >= 0)
        id = id.substring(id.lastIndexOf("/") + 1);
    if (id.length > 8 && id.substring(id.length - 8) === ".desktop")
        id = id.substring(0, id.length - 8);
    if (!id)
        id = String(window.resourceName || "");
    return id;
}

function isMaximized(window) {
    var mode = safeCall(function() {
        return window.maximizeMode;
    }, undefined);
    if (mode !== undefined)
        return Number(mode) === 3;
    try {
        var area = workspace.clientArea(KWin.MaximizeArea, window);
        var g = window.frameGeometry;
        if (!area || !g)
            return false;
        var near = function(a, b) {
            return Math.abs(a - b) <= 2;
        };
        return near(g.width, area.width) && near(g.height, area.height) && near(g.x, area.x) && near(g.y, area.y);
    } catch (e) {
        return false;
    }
}

function desktopIdsFor(window) {
    var ids = [];
    if (window.onAllDesktops === true)
        return ids;
    var desktops = safeCall(function() {
        return window.desktops;
    }, []) || [];
    for (var i = 0; i < desktops.length; i++) {
        var id = desktopIdOf(desktops[i]);
        if (id)
            ids.push(id);
    }
    return ids;
}

function describeWindow(window, activeId) {
    if (!window)
        return null;
    if (window.deleted === true || window.popupWindow === true)
        return null;
    if (window.normalWindow !== true)
        return null;
    if (window.skipTaskbar === true)
        return null;
    var id = windowIdOf(window);
    if (!id)
        return null;

    var desktopIds = desktopIdsFor(window);
    var onAllDesktops = window.onAllDesktops === true || desktopIds.length === 0;
    var output = window.output || null;
    var geometry = window.frameGeometry || null;
    var x = geometry ? Number(geometry.x) : Number(window.x);
    var y = geometry ? Number(geometry.y) : Number(window.y);
    var width = geometry ? Number(geometry.width) : Number(window.width);
    var height = geometry ? Number(geometry.height) : Number(window.height);

    return {
        id: id,
        appId: cleanAppId(window),
        resourceClass: String(window.resourceClass || ""),
        resourceName: String(window.resourceName || ""),
        desktopFile: String(window.desktopFileName || ""),
        title: String(window.caption || ""),
        pid: Number(window.pid || 0),
        output: output && output.name ? String(output.name) : "",
        desktops: desktopIds,
        onAllDesktops: onAllDesktops,
        active: id === activeId,
        minimized: window.minimized === true,
        minimizable: window.minimizable !== false,
        maximized: isMaximized(window),
        maximizable: window.maximizable !== false,
        fullscreen: window.fullScreen === true,
        keepAbove: window.keepAbove === true,
        keepBelow: window.keepBelow === true,
        skipTaskbar: false,
        skipSwitcher: window.skipSwitcher === true,
        demandsAttention: window.demandsAttention === true,
        x: Math.round(x || 0),
        y: Math.round(y || 0),
        width: Math.round(width || 0),
        height: Math.round(height || 0),
        stackingOrder: Number(window.stackingOrder || 0)
    };
}

function describeDesktops() {
    var list = kwinDesktops();
    var result = [];
    for (var i = 0; i < list.length; i++) {
        var desktop = list[i];
        var id = desktopIdOf(desktop);
        if (!id)
            continue;
        var number = Number(safeCall(function() {
            return desktop.x11DesktopNumber;
        }, i + 1));
        result.push({
            id: id,
            name: String(desktop.name || ""),
            number: number > 0 ? number : i + 1,
            position: i
        });
    }
    return result;
}

function cursorOutputName() {
    var pos = safeCall(function() {
        return workspace.cursorPos;
    }, null);
    if (!pos)
        return "";
    var screens = safeCall(function() {
        return workspace.screens;
    }, []) || [];
    for (var i = 0; i < screens.length; i++) {
        var geometry = screens[i] && screens[i].geometry;
        if (!geometry)
            continue;
        if (pos.x >= geometry.x && pos.x < geometry.x + geometry.width && pos.y >= geometry.y && pos.y < geometry.y + geometry.height)
            return String(screens[i].name || "");
    }
    return "";
}

function describeOutputs() {
    var screens = safeCall(function() {
        return workspace.screens;
    }, []) || [];
    var activeScreen = safeCall(function() {
        return workspace.activeScreen;
    }, null);
    var activeName = activeScreen && activeScreen.name ? String(activeScreen.name) : "";
    var result = [];
    for (var i = 0; i < screens.length; i++) {
        var screen = screens[i];
        if (!screen)
            continue;
        var name = String(screen.name || "");
        if (!name)
            continue;
        var geometry = screen.geometry || {};
        var current = safeCall(function() {
            return workspace.currentDesktopForScreen(screen);
        }, null);
        result.push({
            name: name,
            x: Math.round(Number(geometry.x) || 0),
            y: Math.round(Number(geometry.y) || 0),
            width: Math.round(Number(geometry.width) || 0),
            height: Math.round(Number(geometry.height) || 0),
            scale: Number(screen.devicePixelRatio) || 1,
            active: name === activeName,
            currentDesktop: desktopIdOf(current)
        });
    }
    return result;
}

function buildSnapshot() {
    var active = safeCall(function() {
        return workspace.activeWindow;
    }, null);
    var activeId = windowIdOf(active);
    var windows = [];
    var list = kwinWindows();
    for (var i = 0; i < list.length; i++) {
        var window = describeWindow(list[i], activeId);
        if (window)
            windows.push(window);
    }

    var globalDesktop = safeCall(function() {
        return workspace.currentDesktop;
    }, null);
    var activeScreen = safeCall(function() {
        return workspace.activeScreen;
    }, null);

    return {
        activeWindowId: activeId,
        activeOutput: activeScreen && activeScreen.name ? String(activeScreen.name) : "",
        cursorOutput: cursorOutputName(),
        currentDesktop: desktopIdOf(globalDesktop),
        desktops: describeDesktops(),
        outputs: describeOutputs(),
        windows: windows
    };
}

function pushSnapshot() {
    var payload;
    try {
        payload = JSON.stringify(buildSnapshot());
    } catch (e) {
        console.warn("DMS KWin: failed to build snapshot: " + e);
        return;
    }
    if (payload === lastSnapshot)
        return;
    lastSnapshot = payload;
    try {
        callDBus(DMS_KWIN_BUS, DMS_KWIN_PATH, DMS_KWIN_IFACE, "Update", payload);
    } catch (e) {
        lastSnapshot = "";
        console.warn("DMS KWin: bridge update failed: " + e);
    }
}

function schedulePush() {
    if (pushTimer === null) {
        try {
            pushTimer = new QTimer();
            pushTimer.interval = 60;
            pushTimer.timeout.connect(function() {
                try {
                    pushTimer.stop();
                } catch (e) {
                }
                pushSnapshot();
            });
        } catch (e) {
            pushTimer = null;
            pushSnapshot();
            return;
        }
    }
    try {
        pushTimer.start();
    } catch (e) {
        pushSnapshot();
    }
}

function connectSignal(object, signalName, handler) {
    try {
        if (!object)
            return;
        var signal = object[signalName];
        if (signal && typeof signal.connect === "function")
            signal.connect(handler);
    } catch (e) {
    }
}

function wireWindow(window) {
    var id = windowIdOf(window);
    if (!id || wiredWindows[id] === true)
        return;
    wiredWindows[id] = true;
    var update = function() {
        schedulePush();
    };
    var signals = [
        "captionChanged",
        "desktopsChanged",
        "minimizedChanged",
        "fullScreenChanged",
        "activeChanged",
        "outputChanged",
        "skipTaskbarChanged",
        "skipSwitcherChanged",
        "maximizedChanged",
        "maximizeableChanged",
        "minimizeableChanged",
        "demandsAttentionChanged",
        "windowClassChanged",
        "desktopFileNameChanged",
        "keepAboveChanged",
        "keepBelowChanged",
        "hiddenChanged",
        "windowShown",
        "windowHidden"
    ];
    for (var i = 0; i < signals.length; i++)
        connectSignal(window, signals[i], update);
}

function wireDesktop(desktop) {
    var id = desktopIdOf(desktop);
    if (!id || wiredDesktops[id] === true)
        return;
    wiredDesktops[id] = true;
    var update = function() {
        schedulePush();
    };
    connectSignal(desktop, "nameChanged", update);
    connectSignal(desktop, "x11DesktopNumberChanged", update);
}

function wireAll() {
    var windows = kwinWindows();
    for (var i = 0; i < windows.length; i++)
        wireWindow(windows[i]);
    var desktops = kwinDesktops();
    for (var j = 0; j < desktops.length; j++)
        wireDesktop(desktops[j]);
}

function handleWindowAdded(window) {
    wireWindow(window);
    schedulePush();
}

function handleWindowRemoved(window) {
    var id = windowIdOf(window);
    if (id)
        delete wiredWindows[id];
    schedulePush();
}

function handleDesktopsChanged() {
    wireAll();
    schedulePush();
}

function handleCursorMoved() {
    var name = cursorOutputName();
    if (name !== lastCursorOutput) {
        lastCursorOutput = name;
        schedulePush();
    }
}

lastCursorOutput = cursorOutputName();
connectSignal(workspace, "windowAdded", handleWindowAdded);
connectSignal(workspace, "windowRemoved", handleWindowRemoved);
connectSignal(workspace, "windowActivated", schedulePush);
connectSignal(workspace, "desktopsChanged", handleDesktopsChanged);
connectSignal(workspace, "desktopLayoutChanged", schedulePush);
connectSignal(workspace, "currentDesktopChanged", schedulePush);
connectSignal(workspace, "screensChanged", schedulePush);
connectSignal(workspace, "screenOrderChanged", schedulePush);
connectSignal(workspace, "cursorPosChanged", handleCursorMoved);

wireAll();
pushSnapshot();
