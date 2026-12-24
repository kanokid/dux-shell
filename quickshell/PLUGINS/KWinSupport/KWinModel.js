.pragma library

function text(value, fallback) {
    if (value === undefined || value === null)
        return fallback === undefined ? "" : fallback;
    return String(value);
}

function number(value, fallback) {
    const n = Number(value);
    return Number.isFinite(n) ? n : (fallback === undefined ? 0 : fallback);
}

function normalizeDesktop(raw, index) {
    if (!raw || typeof raw !== "object")
        return null;
    const id = text(raw.id);
    if (!id)
        return null;
    return {
        id,
        name: text(raw.name),
        number: number(raw.number, index + 1),
        position: number(raw.position, index),
        active: raw.active === true
    };
}

function normalizeOutput(raw) {
    if (!raw || typeof raw !== "object")
        return null;
    const name = text(raw.name);
    if (!name)
        return null;
    return {
        name,
        x: number(raw.x),
        y: number(raw.y),
        width: number(raw.width),
        height: number(raw.height),
        scale: number(raw.scale, 1) || 1,
        active: raw.active === true,
        currentDesktop: text(raw.currentDesktop)
    };
}

function normalizeWindow(raw, activeWindowId) {
    if (!raw || typeof raw !== "object")
        return null;
    const id = text(raw.id);
    if (!id)
        return null;
    const desktopIds = [];
    if (Array.isArray(raw.desktops)) {
        for (const entry of raw.desktops) {
            const desktopId = text(entry);
            if (desktopId)
                desktopIds.push(desktopId);
        }
    }
    return {
        id,
        appId: text(raw.appId),
        resourceClass: text(raw.resourceClass),
        resourceName: text(raw.resourceName),
        desktopFile: text(raw.desktopFile),
        title: text(raw.title),
        pid: number(raw.pid),
        output: text(raw.output),
        desktops: desktopIds,
        onAllDesktops: raw.onAllDesktops === true || desktopIds.length === 0,
        active: raw.active === true || (!!activeWindowId && id === activeWindowId),
        minimized: raw.minimized === true,
        minimizable: raw.minimizable !== false,
        maximized: raw.maximized === true,
        maximizable: raw.maximizable !== false,
        fullscreen: raw.fullscreen === true,
        keepAbove: raw.keepAbove === true,
        keepBelow: raw.keepBelow === true,
        skipTaskbar: raw.skipTaskbar === true,
        skipSwitcher: raw.skipSwitcher === true,
        demandsAttention: raw.demandsAttention === true,
        x: number(raw.x),
        y: number(raw.y),
        width: number(raw.width),
        height: number(raw.height),
        stackingOrder: number(raw.stackingOrder)
    };
}

function normalizeBridge(raw) {
    const bridge = raw && typeof raw === "object" ? raw : {};
    return {
        pid: number(bridge.pid),
        scriptLoaded: bridge.scriptLoaded === true,
        error: text(bridge.error)
    };
}

function normalizeSnapshot(raw) {
    if (!raw || typeof raw !== "object") {
        return {
            version: 1,
            updatedAt: 0,
            activeWindowId: "",
            activeOutput: "",
            cursorOutput: "",
            currentDesktop: "",
            desktops: [],
            outputs: [],
            windows: [],
            bridge: normalizeBridge({})
        };
    }

    const outputs = [];
    if (Array.isArray(raw.outputs)) {
        for (const entry of raw.outputs) {
            const output = normalizeOutput(entry);
            if (output)
                outputs.push(output);
        }
    }

    const desktops = [];
    if (Array.isArray(raw.desktops)) {
        for (let i = 0; i < raw.desktops.length; i++) {
            const desktop = normalizeDesktop(raw.desktops[i], i);
            if (desktop)
                desktops.push(desktop);
        }
    }
    desktops.sort((a, b) => a.number - b.number || a.position - b.position || a.id.localeCompare(b.id));

    const activeDesktopIds = {};
    for (const output of outputs) {
        if (output.currentDesktop)
            activeDesktopIds[output.currentDesktop] = true;
    }
    if (raw.currentDesktop)
        activeDesktopIds[text(raw.currentDesktop)] = true;
    for (const desktop of desktops)
        desktop.active = activeDesktopIds[desktop.id] === true;

    let activeWindowId = text(raw.activeWindowId);
    if (!activeWindowId && Array.isArray(raw.windows)) {
        for (const win of raw.windows) {
            if (win && win.active === true && win.id !== undefined) {
                activeWindowId = text(win.id);
                break;
            }
        }
    }

    const windows = [];
    if (Array.isArray(raw.windows)) {
        for (const entry of raw.windows) {
            const win = normalizeWindow(entry, activeWindowId);
            if (win)
                windows.push(win);
        }
    }

    return {
        version: number(raw.version, 1),
        updatedAt: number(raw.updatedAt),
        activeWindowId,
        activeOutput: text(raw.activeOutput),
        cursorOutput: text(raw.cursorOutput),
        currentDesktop: text(raw.currentDesktop),
        desktops,
        outputs,
        windows,
        bridge: normalizeBridge(raw.bridge)
    };
}

function desktopName(desktop) {
    if (!desktop)
        return "";
    return desktop.name || "Desktop " + desktop.number;
}

function outputFor(snapshot, outputName) {
    if (!snapshot || !outputName)
        return null;
    for (const output of snapshot.outputs) {
        if (output.name === outputName)
            return output;
    }
    return null;
}

function currentDesktopId(snapshot, outputName) {
    if (!snapshot)
        return "";
    const output = outputFor(snapshot, outputName);
    if (output && output.currentDesktop)
        return output.currentDesktop;
    if (snapshot.currentDesktop)
        return snapshot.currentDesktop;
    if (snapshot.desktops.length > 0)
        return snapshot.desktops[0].id;
    return "";
}

function desktopsForOutput(snapshot, outputName) {
    if (!snapshot)
        return [];
    const currentId = currentDesktopId(snapshot, outputName);
    const list = [];
    for (const desktop of snapshot.desktops) {
        list.push({
            id: desktop.id,
            name: desktop.name,
            number: desktop.number,
            position: desktop.position,
            active: desktop.id === currentId
        });
    }
    return list;
}

function stepDesktop(desktops, currentId, direction, wrap) {
    if (!desktops || desktops.length === 0)
        return null;
    let index = desktops.findIndex(desktop => desktop.id === currentId);
    if (index < 0)
        index = direction > 0 ? -1 : desktops.length;
    const next = index + (direction > 0 ? 1 : -1);
    if (next < 0 || next >= desktops.length)
        return wrap ? desktops[(next + desktops.length) % desktops.length] : null;
    return desktops[next];
}

function windowsOnDesktop(windows, desktopId) {
    if (!windows || !desktopId)
        return windows || [];
    return windows.filter(win => win.onAllDesktops || win.desktops.includes(desktopId));
}

function windowsForOutput(windows, outputName) {
    if (!windows || !outputName)
        return windows || [];
    return windows.filter(win => !win.output || win.output === outputName);
}

function activeWindow(windows) {
    if (!windows)
        return null;
    return windows.find(win => win.active) || null;
}

function windowAppLabel(win) {
    if (!win)
        return "";
    return win.appId || win.desktopFile || win.resourceClass || win.resourceName || "";
}

function windowTitle(win) {
    if (!win)
        return "";
    return win.title || windowAppLabel(win) || "Untitled";
}

function desktopLabelFor(win, desktops) {
    if (!win || win.onAllDesktops)
        return win && win.onAllDesktops ? "All desktops" : "";
    if (!win.desktops || win.desktops.length === 0)
        return "";
    const names = [];
    for (const desktopId of win.desktops) {
        const desktop = (desktops || []).find(entry => entry.id === desktopId);
        names.push(desktop ? desktopName(desktop) : desktopId);
    }
    return names.join(", ");
}

function queryWindows(windows, query, desktops) {
    const tokens = text(query).toLowerCase().trim().split(/\s+/).filter(token => token.length > 0);
    const matches = [];
    for (const win of windows || []) {
        if (win.skipSwitcher === true)
            continue;
        const haystack = [
            win.title,
            win.appId,
            win.resourceClass,
            win.resourceName,
            win.desktopFile,
            desktopLabelFor(win, desktops)
        ].join(" ").toLowerCase();
        if (tokens.some(token => !haystack.includes(token)))
            continue;
        matches.push(win);
    }
    matches.sort((a, b) => {
        if (a.active !== b.active)
            return a.active ? -1 : 1;
        if (a.minimized !== b.minimized)
            return a.minimized ? 1 : -1;
        const titleA = windowTitle(a).toLowerCase();
        const titleB = windowTitle(b).toLowerCase();
        if (titleA !== titleB)
            return titleA.localeCompare(titleB);
        return a.id.localeCompare(b.id);
    });
    return matches;
}

function makeStockToplevels(windows, actions, screens, activeWindowId) {
    const result = [];
    const screenList = Array.isArray(screens) ? screens : [];
    const call = (name, ...args) => {
        if (actions && typeof actions[name] === "function")
            actions[name](...args);
    };

    for (const win of windows || []) {
        if (!win || win.skipTaskbar === true)
            continue;
        const state = {
            minimized: win.minimized === true,
            maximized: win.maximized === true,
            fullscreen: win.fullscreen === true
        };
        let screen = null;
        if (win.output) {
            screen = screenList.find(candidate => candidate && candidate.name === win.output) || null;
            if (!screen)
                screen = { name: win.output };
        }

        const toplevel = {
            address: win.id,
            windowId: win.id,
            kwinWindowId: win.id,
            // Gives CompositorService.windowKey a stable key; it only knows niri/mango ids.
            mangoWindowId: win.id,
            appId: win.appId,
            title: win.title,
            pid: win.pid,
            activated: win.active === true || (!!activeWindowId && win.id === activeWindowId),
            skipSwitcher: win.skipSwitcher === true,
            skipTaskbar: win.skipTaskbar === true,
            screens: screen ? [screen] : [],
            parent: null,
            desktopIds: win.desktops ? win.desktops.slice() : [],
            onAllDesktops: win.onAllDesktops === true,
            outputName: win.output,
            geometry: {
                x: win.x,
                y: win.y,
                width: win.width,
                height: win.height
            },
            activate() {
                call("activate", win.id);
            },
            close() {
                call("close", win.id);
            },
            fullscreenOn() {
                state.fullscreen = true;
                call("setFullscreen", win.id, true);
            },
            setRectangle() {},
            unsetRectangle() {}
        };

        Object.defineProperties(toplevel, {
            minimized: {
                enumerable: true,
                configurable: true,
                get() {
                    return state.minimized;
                },
                set(value) {
                    const next = value === true;
                    if (state.minimized === next)
                        return;
                    state.minimized = next;
                    call("setMinimized", win.id, next);
                }
            },
            maximized: {
                enumerable: true,
                configurable: true,
                get() {
                    return state.maximized;
                },
                set(value) {
                    const next = value === true;
                    if (state.maximized === next)
                        return;
                    state.maximized = next;
                    call("setMaximized", win.id, next);
                }
            },
            fullscreen: {
                enumerable: true,
                configurable: true,
                get() {
                    return state.fullscreen;
                },
                set(value) {
                    const next = value === true;
                    if (state.fullscreen === next)
                        return;
                    state.fullscreen = next;
                    call("setFullscreen", win.id, next);
                }
            }
        });

        result.push(toplevel);
    }
    return result;
}
