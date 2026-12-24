import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import test from "node:test";

const context = vm.createContext({});
vm.runInContext(
    readFileSync(new URL("../KWinModel.js", import.meta.url), "utf8").replace(/^\s*\.pragma.*$/m, ""),
    context
);
const model = context;
const plain = value => JSON.parse(JSON.stringify(value));

test("normalizeSnapshot sorts desktops and resolves per-output current desktop", () => {
    const snapshot = model.normalizeSnapshot({
        updatedAt: 42,
        activeWindowId: "w2",
        currentDesktop: "d2",
        desktops: [
            { id: "d2", name: "Web", number: 2, position: 1 },
            { id: "d1", name: "", number: 1, position: 0 },
            { id: "", name: "broken", number: 3 },
            null
        ],
        outputs: [
            { name: "DP-1", currentDesktop: "d1", active: true },
            { name: "HDMI-A-1", currentDesktop: "d2" }
        ],
        windows: [
            { id: "w1", appId: "kitty", title: "Terminal", desktops: ["d1"], output: "DP-1", active: false },
            { id: "w2", appId: "firefox", title: "Docs", desktops: ["d2"], output: "HDMI-A-1", active: true },
            { id: "w3", title: "All desktops", desktops: [] }
        ],
        bridge: { pid: 123, scriptLoaded: true, error: "" }
    });

    assert.deepEqual(plain(snapshot.desktops.map(d => d.id)), ["d1", "d2"]);
    assert.deepEqual(plain(snapshot.desktops.map(d => d.active)), [true, true]);
    assert.equal(model.desktopName(snapshot.desktops[0]), "Desktop 1");
    assert.equal(model.currentDesktopId(snapshot, "DP-1"), "d1");
    assert.equal(model.currentDesktopId(snapshot, "HDMI-A-1"), "d2");
    assert.equal(model.currentDesktopId(snapshot, "missing"), "d2");
    assert.deepEqual(plain(model.desktopsForOutput(snapshot, "DP-1").map(d => d.active)), [true, false]);
    assert.deepEqual(plain(model.desktopsForOutput(snapshot, "HDMI-A-1").map(d => d.active)), [false, true]);
    assert.equal(snapshot.windows[0].id, "w1");
    assert.equal(snapshot.windows[0].desktops[0], "d1");
    assert.equal(snapshot.windows[1].active, true);
    assert.equal(snapshot.windows[2].onAllDesktops, true);
    assert.equal(snapshot.bridge.scriptLoaded, true);
    assert.equal(snapshot.bridge.pid, 123);
});

test("normalizeSnapshot tolerates missing payloads and marks active from activeWindowId", () => {
    const empty = model.normalizeSnapshot(null);
    assert.deepEqual(plain(empty.desktops), []);
    assert.deepEqual(plain(empty.windows), []);
    assert.equal(empty.currentDesktop, "");

    const snapshot = model.normalizeSnapshot({
        windows: [
            { id: "a", title: "Alpha", active: false, desktops: [] },
            { id: "b", title: "Beta", active: true, desktops: [] }
        ],
        activeWindowId: "a"
    });
    assert.equal(snapshot.windows[0].active, true);
    assert.equal(snapshot.windows[1].active, true);
});

test("stepDesktop honours direction, bounds and wrap", () => {
    const desktops = [
        { id: "a", number: 1 },
        { id: "b", number: 2 },
        { id: "c", number: 3 }
    ];
    assert.equal(model.stepDesktop(desktops, "b", 1, false).id, "c");
    assert.equal(model.stepDesktop(desktops, "b", -1, false).id, "a");
    assert.equal(model.stepDesktop(desktops, "c", 1, false), null);
    assert.equal(model.stepDesktop(desktops, "c", 1, true).id, "a");
    assert.equal(model.stepDesktop(desktops, "a", -1, true).id, "c");
    assert.equal(model.stepDesktop(desktops, "missing", 1, false).id, "a");
    assert.equal(model.stepDesktop([], "a", 1, true), null);
});

test("windowsOnDesktop keeps all-desktop windows and matches desktop ids", () => {
    const windows = [
        { id: "a", desktops: ["d1"], onAllDesktops: false },
        { id: "b", desktops: [], onAllDesktops: true },
        { id: "c", desktops: ["d2"], onAllDesktops: false },
        { id: "d", desktops: ["d1", "d2"], onAllDesktops: false }
    ];
    assert.deepEqual(plain(model.windowsOnDesktop(windows, "d1").map(w => w.id)), ["a", "b", "d"]);
    assert.deepEqual(plain(model.windowsOnDesktop(windows, "d2").map(w => w.id)), ["b", "c", "d"]);
    assert.deepEqual(plain(model.windowsOnDesktop(windows, "").map(w => w.id)), ["a", "b", "c", "d"]);
});

test("queryWindows matches tokens across title, app id and desktop name", () => {
    const desktops = [
        { id: "d1", name: "Code", number: 1 },
        { id: "d2", name: "Web", number: 2 }
    ];
    const windows = [
        { id: "1", appId: "code", title: "Editor", desktops: ["d1"], onAllDesktops: false, skipSwitcher: false, active: false, minimized: false },
        { id: "2", appId: "firefox", title: "Docs", desktops: ["d2"], onAllDesktops: false, skipSwitcher: false, active: true, minimized: false },
        { id: "3", appId: "firefox", title: "Hidden", desktops: ["d2"], onAllDesktops: false, skipSwitcher: true, active: false, minimized: false },
        { id: "4", appId: "mail", title: "Inbox", desktops: [], onAllDesktops: true, skipSwitcher: false, active: false, minimized: true }
    ];
    assert.deepEqual(plain(model.queryWindows(windows, "web", desktops).map(w => w.id)), ["2"]);
    assert.deepEqual(plain(model.queryWindows(windows, "all desktops", desktops).map(w => w.id)), ["4"]);
    assert.deepEqual(plain(model.queryWindows(windows, "editor", desktops).map(w => w.id)), ["1"]);
    assert.deepEqual(plain(model.queryWindows(windows, "", desktops).map(w => w.id)), ["2", "1", "4"]);
    assert.deepEqual(plain(model.queryWindows(windows, "hidden", desktops)), []);
    assert.equal(model.desktopLabelFor(windows[3], desktops), "All desktops");
});

test("makeStockToplevels provides the Toplevel surface stock widgets use", () => {
    const calls = [];
    const actions = {
        activate: id => calls.push(["activate", id]),
        close: id => calls.push(["close", id]),
        setMinimized: (id, value) => calls.push(["setMinimized", id, value]),
        setMaximized: (id, value) => calls.push(["setMaximized", id, value]),
        setFullscreen: (id, value) => calls.push(["setFullscreen", id, value])
    };
    const screen = { name: "DP-1", width: 2560, height: 1440 };
    const windows = [
        { id: "w1", appId: "kitty", title: "Term", pid: 42, output: "DP-1", desktops: ["d1"], onAllDesktops: false, active: false, minimized: false, maximized: false, fullscreen: false, skipTaskbar: false, skipSwitcher: false, x: 10, y: 20, width: 800, height: 600 },
        { id: "w2", appId: "panel", title: "Panel", pid: 7, output: "DP-1", desktops: ["d1"], onAllDesktops: false, active: false, skipTaskbar: true, x: 0, y: 0, width: 100, height: 40 },
        { id: "w3", appId: "other", title: "Other", pid: 8, output: "HDMI-A-1", desktops: [], onAllDesktops: true, active: true, minimized: true, maximized: true, fullscreen: true, skipTaskbar: false, skipSwitcher: true, x: 1, y: 2, width: 3, height: 4 }
    ];
    const toplevels = model.makeStockToplevels(windows, actions, [screen], "w1");
    assert.equal(toplevels.length, 2);
    const first = toplevels[0];
    assert.equal(first.address, "w1");
    assert.equal(first.kwinWindowId, "w1");
    assert.equal(first.mangoWindowId, "w1");
    assert.equal(first.appId, "kitty");
    assert.equal(first.title, "Term");
    assert.equal(first.pid, 42);
    assert.equal(first.activated, true);
    assert.equal(first.screens.length, 1);
    assert.equal(first.screens[0], screen);
    assert.deepEqual(plain({ ...first.geometry }), { x: 10, y: 20, width: 800, height: 600 });

    first.activate();
    first.close();
    first.minimized = true;
    first.minimized = true;
    first.maximized = true;
    first.fullscreenOn();
    first.fullscreen = false;
    assert.deepEqual(plain(calls), [
        ["activate", "w1"],
        ["close", "w1"],
        ["setMinimized", "w1", true],
        ["setMaximized", "w1", true],
        ["setFullscreen", "w1", true],
        ["setFullscreen", "w1", false]
    ]);

    const second = toplevels[1];
    assert.equal(second.activated, true);
    assert.equal(second.minimized, true);
    assert.equal(second.maximized, true);
    assert.equal(second.fullscreen, true);
    assert.equal(second.skipSwitcher, true);
    assert.equal(second.screens[0].name, "HDMI-A-1");
    assert.deepEqual(plain(Array.from(second.desktopIds)), []);
});
