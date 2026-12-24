#!/usr/bin/env python3
"""Integration tests for kwin_bridge.py against a mock KWin service.

Run under a private bus:
    dbus-run-session -- python3 tests/test_bridge.py
"""

import asyncio
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bridge" / "vendor"))

from dbus_next import BusType, Message, MessageType, NameFlag  # noqa: E402
from dbus_next.aio import MessageBus  # noqa: E402
from dbus_next.service import ServiceInterface, method  # noqa: E402

BUS_NAME = "dev.duxlabs.KWinBridge"
OBJECT_PATH = "/dev/duxlabs/KWinBridge"
INTERFACE = "dev.duxlabs.KWinBridge"
KWIN_BUS_NAME = "org.kde.KWin"
SCRIPT_LABEL = "dms-kwin-support"

SCRIPTING_XML = """<node>
  <interface name="org.kde.kwin.Scripting">
    <method name="loadScript">
      <arg direction="in" type="s"/><arg direction="in" type="s"/><arg direction="out" type="i"/>
    </method>
    <method name="unloadScript">
      <arg direction="in" type="s"/><arg direction="out" type="b"/>
    </method>
    <method name="isScriptLoaded">
      <arg direction="in" type="s"/><arg direction="out" type="b"/>
    </method>
    <method name="start"/>
  </interface>
</node>"""

BRIDGE_XML = """<node>
  <interface name="dev.duxlabs.KWinBridge">
    <method name="Update"><arg direction="in" type="s"/></method>
    <method name="GetState"><arg direction="out" type="s"/></method>
  </interface>
</node>"""

SNAPSHOT_ONE = {
    "activeWindowId": "w1",
    "activeOutput": "DP-1",
    "cursorOutput": "DP-1",
    "currentDesktop": "d1",
    "desktops": [
        {"id": "d1", "name": "One", "number": 1, "position": 0},
        {"id": "d2", "name": "Two", "number": 2, "position": 1},
    ],
    "outputs": [
        {"name": "DP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1.0, "active": True, "currentDesktop": "d1"}
    ],
    "windows": [
        {
            "id": "w1",
            "appId": "kitty",
            "title": "Terminal",
            "pid": 42,
            "output": "DP-1",
            "desktops": ["d1"],
            "onAllDesktops": False,
            "active": True,
            "minimized": False,
            "maximized": False,
            "fullscreen": False,
        }
    ],
}

SNAPSHOT_TWO = {
    **SNAPSHOT_ONE,
    "activeWindowId": "w2",
    "windows": [
        {
            "id": "w2",
            "appId": "firefox",
            "title": "Docs",
            "pid": 43,
            "output": "DP-1",
            "desktops": ["d2"],
            "onAllDesktops": False,
            "active": True,
            "minimized": False,
            "maximized": True,
            "fullscreen": False,
        }
    ],
}


class MockScript(ServiceInterface):
    def __init__(self, label, path, recorder):
        super().__init__("org.kde.kwin.Script")
        self.label = label
        self.path = path
        self.recorder = recorder

    @method()
    async def run(self) -> None:
        self.recorder.append((self.label, self.path, Path(self.path).read_text(encoding="utf-8")))


class MockScripting(ServiceInterface):
    def __init__(self, kwin, snapshot):
        super().__init__("org.kde.kwin.Scripting")
        self.kwin = kwin
        self.snapshot = snapshot
        self.scripts = {}
        self.script_objects = {}
        self.pending_unloads = {}
        self.removed = {}
        self.next_id = 0
        self.start_count = 0
        self.push_tasks = []

    @method()
    async def loadScript(self, filePath: "s", pluginName: "s") -> "i":
        if pluginName in self.scripts:
            return -1
        if pluginName in self.pending_unloads:
            return -1
        script_id = self.next_id
        self.next_id += 1
        script = MockScript(pluginName, filePath, self.kwin.script_runs)
        self.scripts[pluginName] = {
            "id": script_id,
            "path": filePath,
            "started": False,
            "interface": script,
        }
        self.script_objects[pluginName] = script
        self.kwin.bus.export(f"/Scripting/Script{script_id}", script)
        self.kwin.loads.append((pluginName, filePath))
        return script_id

    @method()
    async def unloadScript(self, pluginName: "s") -> "b":
        self.kwin.unloads.append(pluginName)
        entry = self.scripts.get(pluginName)
        if entry is None or pluginName in self.pending_unloads:
            return False
        loop = asyncio.get_running_loop()

        def remove():
            self.pending_unloads.pop(pluginName, None)
            current = self.scripts.pop(pluginName, None)
            if current is None:
                return
            iface = current["interface"]
            try:
                self.kwin.bus.unexport(f"/Scripting/Script{current['id']}", iface)
            except Exception:
                pass
            self.script_objects.pop(pluginName, None)
            self.removed[pluginName] = True

        self.pending_unloads[pluginName] = loop.call_later(0.1, remove)
        return True

    @method()
    async def isScriptLoaded(self, pluginName: "s") -> "b":
        return pluginName in self.scripts or pluginName in self.pending_unloads

    @method()
    async def start(self) -> None:
        self.start_count += 1
        for label, entry in list(self.scripts.items()):
            if entry["started"]:
                continue
            entry["started"] = True
            if label == SCRIPT_LABEL:
                task = asyncio.create_task(self.push_snapshot())
                self.push_tasks.append(task)

    async def push_snapshot(self):
        await asyncio.sleep(0.05)
        for _ in range(20):
            try:
                reply = await self.kwin.bus.call(
                    Message(
                        destination=BUS_NAME,
                        path=OBJECT_PATH,
                        interface=INTERFACE,
                        member="Update",
                        signature="s",
                        body=[json.dumps(self.snapshot)],
                    )
                )
                if reply.message_type != MessageType.ERROR:
                    return
            except Exception:
                pass
            await asyncio.sleep(0.05)

    def cancel_pending(self):
        for handle in self.pending_unloads.values():
            handle.cancel()
        self.pending_unloads.clear()


class MockKWin:
    def __init__(self, snapshot):
        self.snapshot = snapshot
        self.bus = None
        self.loads = []
        self.unloads = []
        self.script_runs = []
        self.scripting = None

    async def start(self):
        self.bus = await MessageBus(bus_type=BusType.SESSION).connect()
        reply = await self.bus.request_name(KWIN_BUS_NAME, NameFlag.DO_NOT_QUEUE)
        if reply is None:
            raise AssertionError("failed to own org.kde.KWin")
        self.scripting = MockScripting(self, self.snapshot)
        self.bus.export("/Scripting", self.scripting)

    async def stop(self):
        if self.bus is None:
            return
        self.scripting.cancel_pending()
        for task in self.scripting.push_tasks:
            task.cancel()
        await asyncio.gather(*self.scripting.push_tasks, return_exceptions=True)
        self.bus.disconnect()
        self.bus = None


def read_state(state_dir: Path):
    path = state_dir / "state.json"
    if not path.exists():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


async def wait_until(predicate, timeout=5.0, message="condition not met"):
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    last_error = None
    while loop.time() < deadline:
        try:
            result = predicate()
            if asyncio.iscoroutine(result):
                result = await result
            if result:
                return result
        except Exception as exc:
            last_error = exc
        await asyncio.sleep(0.05)
    raise AssertionError(f"{message} (last error: {last_error})")


async def bridge_call(bus, member, signature="", body=None):
    reply = await bus.call(
        Message(
            destination=BUS_NAME,
            path=OBJECT_PATH,
            interface=INTERFACE,
            member=member,
            signature=signature,
            body=body or [],
        )
    )
    return reply


async def expect_bridge_ok(bus, member, signature="", body=None):
    reply = await bridge_call(bus, member, signature, body)
    assert reply.message_type != MessageType.ERROR, f"{member} failed: {reply.body}"
    return reply


async def main():
    state_dir = Path(tempfile.mkdtemp(prefix="dms-kwin-test-"))
    env = dict(os.environ, DMS_KWIN_STATE_DIR=str(state_dir), PYTHONDONTWRITEBYTECODE="1")
    process = subprocess.Popen(
        [sys.executable, str(ROOT / "bridge" / "kwin_bridge.py"), "daemon"],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )

    mock = MockKWin(SNAPSHOT_ONE)
    await mock.start()
    bus = await MessageBus(bus_type=BusType.SESSION).connect()

    try:
        await wait_until(
            lambda: (state := read_state(state_dir)) is not None
            and state.get("bridge", {}).get("scriptLoaded") is True
            and state.get("windows", [{}])[0].get("id") == "w1",
            timeout=6,
            message="bridge never published the initial script snapshot",
        )

        state = read_state(state_dir)
        assert state["desktops"][0]["id"] == "d1"
        assert state["bridge"]["pid"] == process.pid
        assert any(label == SCRIPT_LABEL for label, _ in mock.loads), mock.loads
        loaded_path = Path(next(path for label, path in mock.loads if label == SCRIPT_LABEL))
        assert loaded_path.name == "kwin_script.js"
        assert mock.scripting.start_count >= 1

        reply = await expect_bridge_ok(bus, "GetState")
        remote_state = json.loads(reply.body[0])
        assert remote_state["windows"][0]["id"] == "w1"

        async def run_action(member, signature, body, needles):
            before = len(mock.script_runs)
            await expect_bridge_ok(bus, member, signature, body)
            await wait_until(lambda: len(mock.script_runs) == before + 1, message=f"{member} did not run a script")
            label, path, source = mock.script_runs[-1]
            assert label.startswith("dms-kwin-"), label
            assert all(needle in source for needle in needles), (member, source)
            assert not list((state_dir / "actions").glob("*.js"))
            return source

        source = await run_action("ActivateWindow", "s", ["w1"], [
            'var dmsWindowId = "w1";',
            "workspace.activeWindow = dmsTarget;",
            "dmsTarget.minimized = false;",
        ])
        assert 'workspace.windowList()' in source

        await run_action("MinimizeWindow", "sb", ["w1", True], [
            "dmsTarget.minimizable === false",
            "dmsTarget.minimized = true;",
        ])
        await run_action("MaximizeWindow", "sb", ["w1", True], [
            "dmsTarget.setMaximize(true, true);",
        ])
        await run_action("FullscreenWindow", "sb", ["w1", False], [
            "dmsTarget.fullScreen = false;",
        ])
        await run_action("CloseWindow", "s", ["w1"], [
            "dmsTarget.closeWindow();",
        ])
        await run_action("MoveWindowToDesktop", "ss", ["w1", "d2"], [
            'var dmsDesktopId = "d2";',
            "dmsTarget.desktops = [dmsDesktop];",
        ])
        await run_action("SetWindowOnAllDesktops", "sb", ["w1", True], [
            "dmsTarget.onAllDesktops = true;",
        ])
        await run_action("SwitchDesktop", "ss", ["d2", "HDMI-A-1"], [
            'var dmsOutputName = "HDMI-A-1";',
            "workspace.setCurrentDesktopForScreen(dmsDesktop, dmsOutput);",
            "workspace.currentDesktop = dmsDesktop;",
        ])
        await run_action("CreateDesktop", "s", ["Work"], [
            'var dmsDesktopName = "Work";',
            "workspace.createDesktop(workspace.desktops.length, dmsDesktopName);",
        ])
        await run_action("RenameDesktop", "ss", ["d2", "Web"], [
            'dmsDesktop.name = "Web";',
        ])
        await run_action("RemoveDesktop", "s", ["d2"], [
            "workspace.removeDesktop(dmsDesktop);",
        ])
        await run_action("MoveWindowToOutput", "ss", ["w1", "HDMI-A-1"], [
            "workspace.sendClientToScreen(dmsTarget, dmsOutput);",
        ])

        assert any(label.startswith("dms-kwin-activate-") for label in mock.unloads), mock.unloads
        assert len(set(mock.unloads)) == len(mock.unloads), "transient labels must be unique"

        await expect_bridge_ok(bus, "Update", "s", ["not json"])
        await asyncio.sleep(0.1)
        assert read_state(state_dir)["windows"][0]["id"] == "w1"

        before_updates = read_state(state_dir)["updatedAt"]
        await expect_bridge_ok(bus, "Refresh")
        await wait_until(
            lambda: (state := read_state(state_dir)) is not None
            and state["updatedAt"] > before_updates
            and state["bridge"]["scriptLoaded"] is True,
            timeout=5,
            message="Refresh did not reload the script and republish state",
        )
        assert mock.unloads.count(SCRIPT_LABEL) >= 1
        assert sum(1 for label, _ in mock.loads if label == SCRIPT_LABEL) >= 2

        await mock.stop()
        await wait_until(
            lambda: (state := read_state(state_dir)) is not None
            and state["bridge"]["scriptLoaded"] is False
            and "KWin is not running" in state["bridge"]["error"],
            timeout=3,
            message="bridge did not notice KWin leaving the bus",
        )

        mock2 = MockKWin(SNAPSHOT_TWO)
        await mock2.start()
        await wait_until(
            lambda: (state := read_state(state_dir)) is not None
            and state["bridge"]["scriptLoaded"] is True
            and state["windows"]
            and state["windows"][0]["id"] == "w2",
            timeout=6,
            message="bridge did not reload after KWin restarted",
        )
        assert any(label == SCRIPT_LABEL for label, _ in mock2.loads), mock2.loads

        process.send_signal(signal.SIGTERM)
        await wait_until(lambda: process.poll() is not None, timeout=4, message="bridge did not exit on SIGTERM")
        await wait_until(
            lambda: SCRIPT_LABEL in mock2.unloads,
            timeout=1,
            message="bridge did not unload its KWin script on exit",
        )
        await wait_until(
            lambda: not (state_dir / "state.json").exists(),
            timeout=1,
            message="bridge did not remove its state file on exit",
        )
        await mock2.stop()
    except Exception:
        if process.poll() is None:
            process.kill()
        _, stderr = process.communicate(timeout=5)
        print("bridge stderr:\n" + stderr, file=sys.stderr)
        raise
    finally:
        try:
            bus.disconnect()
        except Exception:
            pass
        shutil.rmtree(state_dir, ignore_errors=True)

    print("bridge integration tests passed")


if __name__ == "__main__":
    asyncio.run(main())
