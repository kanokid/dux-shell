import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import test from "node:test";

function signal() {
    const handlers = [];
    return {
        connect(fn) {
            handlers.push(fn);
        },
        emit(...args) {
            for (const fn of handlers.slice())
                fn(...args);
        }
    };
}

function desktop(id, name, number) {
    return { id, name, x11DesktopNumber: number, nameChanged: signal(), x11DesktopNumberChanged: signal() };
}

function window({ id, appId = "", title = "", desktops = [], onAllDesktops = false, ...rest }) {
    const win = {
        internalId: id,
        resourceClass: appId,
        caption: title,
        desktops,
        onAllDesktops,
        normalWindow: true,
        deleted: false,
        popupWindow: false,
        skipTaskbar: false,
        pid: 100,
        output: null,
        frameGeometry: { x: 10, y: 20, width: 800, height: 600 },
        stackingOrder: 1,
        captionChanged: signal(),
        desktopsChanged: signal(),
        minimizedChanged: signal(),
        fullScreenChanged: signal(),
        activeChanged: signal(),
        outputChanged: signal(),
        frameGeometryChanged: signal(),
        skipTaskbarChanged: signal(),
        skipSwitcherChanged: signal(),
        maximizedChanged: signal(),
        maximizeableChanged: signal(),
        minimizeableChanged: signal(),
        demandsAttentionChanged: signal(),
        windowClassChanged: signal(),
        desktopFileNameChanged: signal(),
        keepAboveChanged: signal(),
        keepBelowChanged: signal(),
        hiddenChanged: signal(),
        windowShown: signal(),
        windowHidden: signal(),
        ...rest
    };
    return win;
}

function loadScript(initial) {
    const updates = [];
    const timers = [];
    class MockTimer {
        constructor() {
            this.interval = 0;
            this.active = false;
            this.timeout = signal();
            timers.push(this);
        }
        start() {
            this.active = true;
        }
        stop() {
            this.active = false;
        }
        fire() {
            if (this.active)
                this.timeout.emit();
        }
    }

    const workspace = {
        activeWindow: initial.activeWindow ?? null,
        desktops: initial.desktops,
        screens: initial.screens,
        activeScreen: initial.activeScreen ?? null,
        cursorPos: initial.cursorPos ?? { x: 50, y: 50 },
        currentDesktop: initial.currentDesktop ?? null,
        windowList() {
            return initial.windows;
        },
        currentDesktopForScreen(screen) {
            return initial.currentDesktopByScreen?.[screen.name] ?? null;
        },
        windowAdded: signal(),
        windowRemoved: signal(),
        windowActivated: signal(),
        desktopsChanged: signal(),
        desktopLayoutChanged: signal(),
        currentDesktopChanged: signal(),
        screensChanged: signal(),
        screenOrderChanged: signal(),
        cursorPosChanged: signal()
    };

    const context = vm.createContext({
        workspace,
        KWin: { MaximizeArea: 4 },
        QTimer: MockTimer,
        callDBus(service, path, iface, method, payload) {
            assert.equal(service, "dev.duxlabs.KWinBridge");
            assert.equal(path, "/dev/duxlabs/KWinBridge");
            assert.equal(iface, "dev.duxlabs.KWinBridge");
            assert.equal(method, "Update");
            updates.push(JSON.parse(payload));
        },
        console: { warn() {}, log() {} }
    });
    vm.runInContext(readFileSync(new URL("../bridge/kwin_script.js", import.meta.url), "utf8"), context);

    const flush = () => {
        for (let guard = 0; guard < 20; guard++) {
            const active = timers.filter(timer => timer.active);
            if (active.length === 0)
                return;
            for (const timer of active)
                timer.fire();
        }
        throw new Error("timer never settled");
    };
    return { workspace, updates, flush, timers };
}

const d1 = desktop("d1", "Code", 1);
const d2 = desktop("d2", "Web", 2);
const screen1 = { name: "DP-1", geometry: { x: 0, y: 0, width: 1920, height: 1080 }, devicePixelRatio: 1 };
const screen2 = { name: "HDMI-A-1", geometry: { x: 1920, y: 0, width: 1920, height: 1080 }, devicePixelRatio: 1.5 };

test("KWin script pushes a filtered snapshot on load", () => {
    const app = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1], skipSwitcher: true, maximizeMode: 3, output: screen1 });
    const dialog = window({ id: "w2", appId: "kate", title: "Save?", desktops: [d1], normalWindow: false, dialog: true });
    const hidden = window({ id: "w3", appId: "panel", title: "Panel", desktops: [d1], skipTaskbar: true });
    const all = window({ id: "w4", appId: "org.kde.dolphin", title: "Dolphin", desktops: [], onAllDesktops: true, output: screen2, fullScreen: true, outputName: "HDMI-A-1" });
    const env = loadScript({
        windows: [app, dialog, hidden, all],
        desktops: [d1, d2],
        screens: [screen1, screen2],
        activeWindow: app,
        activeScreen: screen1,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1, "HDMI-A-1": d2 },
        cursorPos: { x: 50, y: 50 }
    });

    assert.equal(env.updates.length, 1);
    const snapshot = env.updates[0];
    assert.equal(snapshot.activeWindowId, "w1");
    assert.equal(snapshot.activeOutput, "DP-1");
    assert.equal(snapshot.cursorOutput, "DP-1");
    assert.equal(snapshot.currentDesktop, "d1");
    assert.deepEqual(snapshot.desktops.map(d => d.id), ["d1", "d2"]);
    assert.deepEqual(snapshot.outputs, [
        { name: "DP-1", x: 0, y: 0, width: 1920, height: 1080, scale: 1, active: true, currentDesktop: "d1" },
        { name: "HDMI-A-1", x: 1920, y: 0, width: 1920, height: 1080, scale: 1.5, active: false, currentDesktop: "d2" }
    ]);
    assert.deepEqual(snapshot.windows.map(w => w.id), ["w1", "w4"]);
    assert.equal(snapshot.windows[0].appId, "kitty");
    assert.equal(snapshot.windows[0].active, true);
    assert.equal(snapshot.windows[0].maximized, true);
    assert.equal(snapshot.windows[0].skipSwitcher, true);
    assert.equal(snapshot.windows[0].output, "DP-1");
    assert.deepEqual(snapshot.windows[0].desktops, ["d1"]);
    assert.equal(snapshot.windows[0].onAllDesktops, false);
    assert.deepEqual(snapshot.windows[0].frameGeometry, undefined);
    assert.deepEqual(
        { x: snapshot.windows[0].x, y: snapshot.windows[0].y, width: snapshot.windows[0].width, height: snapshot.windows[0].height },
        { x: 10, y: 20, width: 800, height: 600 }
    );
    assert.equal(snapshot.windows[1].appId, "org.kde.dolphin");
    assert.equal(snapshot.windows[1].onAllDesktops, true);
    assert.equal(snapshot.windows[1].fullscreen, true);
});

test("window mutations and desktop changes schedule one debounced update", () => {
    const app = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1] });
    const env = loadScript({
        windows: [app],
        desktops: [d1],
        screens: [screen1],
        activeWindow: app,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1 }
    });
    assert.equal(env.updates.length, 1);

    app.caption = "Renamed";
    app.minimized = true;
    app.captionChanged.emit();
    app.minimizedChanged.emit();
    assert.equal(env.updates.length, 1, "changes wait for the debounce timer");
    env.flush();
    assert.equal(env.updates.length, 2);
    assert.equal(env.updates[1].windows[0].title, "Renamed");
    assert.equal(env.updates[1].windows[0].minimized, true);

    app.captionChanged.emit();
    env.flush();
    assert.equal(env.updates.length, 2, "an identical snapshot is not re-sent");
});

test("windowAdded wires signals and desktopsChanged follows new desktop names", () => {
    const app = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1] });
    const initial = {
        windows: [app],
        desktops: [d1],
        screens: [screen1],
        activeWindow: app,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1 }
    };
    const env = loadScript(initial);
    const added = window({ id: "w9", appId: "firefox", title: "New", desktops: [d2] });
    initial.windows.push(added);
    env.workspace.windowAdded.emit(added);
    env.flush();
    assert.equal(env.updates.length, 2);
    assert.deepEqual(env.updates[1].windows.map(w => w.id), ["w1", "w9"]);

    added.caption = "Updated";
    added.captionChanged.emit();
    env.flush();
    assert.equal(env.updates.length, 3);
    assert.equal(env.updates[2].windows.find(w => w.id === "w9").title, "Updated");

    env.workspace.desktops.push(d2);
    env.workspace.desktopsChanged.emit();
    env.flush();
    d2.name = "Renamed desktop";
    d2.nameChanged.emit();
    env.flush();
    assert.equal(env.updates.at(-1).desktops.find(d => d.id === "d2").name, "Renamed desktop");

    initial.windows = initial.windows.filter(win => win !== added);
    env.workspace.windowRemoved.emit(added);
    env.flush();
    assert.deepEqual(env.updates.at(-1).windows.map(w => w.id), ["w1"]);
});

test("focus and desktop signals push a single updated snapshot", () => {
    const first = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1], output: screen1 });
    const second = window({ id: "w2", appId: "firefox", title: "Docs", desktops: [d2], output: screen2 });
    const env = loadScript({
        windows: [first, second],
        desktops: [d1, d2],
        screens: [screen1, screen2],
        activeWindow: first,
        activeScreen: screen1,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1, "HDMI-A-1": d2 },
        cursorPos: { x: 50, y: 50 }
    });
    assert.equal(env.updates.length, 1);

    env.workspace.activeWindow = second;
    env.workspace.activeScreen = screen2;
    env.workspace.currentDesktop = d2;
    env.workspace.windowActivated.emit(second);
    env.workspace.currentDesktopChanged.emit(d1);
    env.flush();

    assert.equal(env.updates.length, 2);
    const snapshot = env.updates[1];
    assert.equal(snapshot.activeWindowId, "w2");
    assert.equal(snapshot.activeOutput, "HDMI-A-1");
    assert.equal(snapshot.currentDesktop, "d2");
    assert.deepEqual(snapshot.windows.map(w => w.active), [false, true]);
    assert.equal(snapshot.outputs[0].currentDesktop, "d1");
    assert.equal(snapshot.outputs[1].currentDesktop, "d2");
});

test("older KWin without per-output desktops still reports the global desktop", () => {
    const app = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1], output: screen1 });
    const env = loadScript({
        windows: [app],
        desktops: [d1],
        screens: [screen1],
        activeWindow: app,
        activeScreen: screen1,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1 }
    });
    delete env.workspace.currentDesktopForScreen;
    env.workspace.desktopLayoutChanged.emit();
    env.flush();

    const snapshot = env.updates.at(-1);
    assert.equal(snapshot.currentDesktop, "d1");
    assert.equal(snapshot.outputs[0].currentDesktop, "");
});

test("cursor movement only pushes when the pointer enters another output", () => {
    const app = window({ id: "w1", appId: "kitty", title: "Terminal", desktops: [d1], output: screen1 });
    const env = loadScript({
        windows: [app],
        desktops: [d1],
        screens: [screen1, screen2],
        activeWindow: app,
        currentDesktop: d1,
        currentDesktopByScreen: { "DP-1": d1, "HDMI-A-1": d1 },
        cursorPos: { x: 50, y: 50 }
    });
    assert.equal(env.updates.length, 1);

    env.workspace.cursorPos = { x: 100, y: 100 };
    env.workspace.cursorPosChanged.emit();
    env.flush();
    assert.equal(env.updates.length, 1, "moving inside the same output is ignored");

    env.workspace.cursorPos = { x: 2000, y: 100 };
    env.workspace.cursorPosChanged.emit();
    env.flush();
    assert.equal(env.updates.length, 2);
    assert.equal(env.updates[1].cursorOutput, "HDMI-A-1");
});
