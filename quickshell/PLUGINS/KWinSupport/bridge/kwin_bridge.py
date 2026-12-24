#!/usr/bin/env python3
"""DMS KWin Support bridge.

KWin exposes no foreign-toplevel protocol, so window state travels through a
KWin script that calls back into this session-bus service. The service writes a
snapshot atomically for the QML plugin and performs actions by running short
throwaway KWin scripts, the same mechanism plasma tools use.
"""

import asyncio
import ctypes
import json
import os
import signal
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "vendor"))

from dbus_next import BusType, DBusError, MessageType, NameFlag, RequestNameReply  # noqa: E402
from dbus_next.aio import MessageBus  # noqa: E402
from dbus_next.constants import ErrorType  # noqa: E402
from dbus_next.service import ServiceInterface, method  # noqa: E402

BUS_NAME = "dev.duxlabs.KWinBridge"
OBJECT_PATH = "/dev/duxlabs/KWinBridge"
INTERFACE = "dev.duxlabs.KWinBridge"

KWIN_BUS_NAME = "org.kde.KWin"
KWIN_SCRIPTING_PATH = "/Scripting"
KWIN_SCRIPTING_INTERFACE = "org.kde.kwin.Scripting"
KWIN_SCRIPT_INTERFACE = "org.kde.kwin.Script"
SCRIPT_LABEL = "dms-kwin-support"

SCRIPTING_XML = """<node>
  <interface name="org.kde.kwin.Scripting">
    <method name="loadScript">
      <arg direction="in" type="s" name="filePath"/>
      <arg direction="in" type="s" name="pluginName"/>
      <arg direction="out" type="i" name="scriptId"/>
    </method>
    <method name="unloadScript">
      <arg direction="in" type="s" name="pluginName"/>
      <arg direction="out" type="b"/>
    </method>
    <method name="isScriptLoaded">
      <arg direction="in" type="s" name="pluginName"/>
      <arg direction="out" type="b"/>
    </method>
    <method name="start"/>
  </interface>
</node>"""

SCRIPT_XML = """<node>
  <interface name="org.kde.kwin.Script">
    <method name="run"/>
    <method name="stop"/>
  </interface>
</node>"""

FDO_XML = """<node>
  <interface name="org.freedesktop.DBus">
    <method name="GetNameOwner">
      <arg direction="in" type="s" name="name"/>
      <arg direction="out" type="s" name="owner"/>
    </method>
    <signal name="NameOwnerChanged">
      <arg type="s" name="name"/>
      <arg type="s" name="old_owner"/>
      <arg type="s" name="new_owner"/>
    </signal>
  </interface>
</node>"""


def state_directory() -> Path:
    override = os.environ.get("DMS_KWIN_STATE_DIR", "")
    if override:
        return Path(override)
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    if runtime:
        return Path(runtime) / "dms-kwin-support"
    return Path("/tmp") / f"dms-kwin-support-{os.getuid()}"


def log(message: str) -> None:
    print(f"[kwin-support] {message}", file=sys.stderr, flush=True)


def js_literal(value: str) -> str:
    return json.dumps(str(value), ensure_ascii=True)


def write_json_atomic(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".state-", suffix=".json", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, separators=(",", ":"))
        os.chmod(tmp_name, 0o600)
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def find_window_prelude(window_id: str) -> str:
    return f"""
var dmsWindowId = {js_literal(window_id)};
var dmsTarget = null;
var dmsWindows = workspace.windowList();
for (var dmsIndex = 0; dmsIndex < dmsWindows.length; dmsIndex++) {{
    var dmsWindow = dmsWindows[dmsIndex];
    if (dmsWindow && String(dmsWindow.internalId) === dmsWindowId) {{
        dmsTarget = dmsWindow;
        break;
    }}
}}
"""


def find_desktop_prelude(desktop_id: str) -> str:
    return f"""
var dmsDesktopId = {js_literal(desktop_id)};
var dmsDesktop = null;
var dmsDesktops = workspace.desktops;
for (var dmsIndex = 0; dmsIndex < dmsDesktops.length; dmsIndex++) {{
    if (dmsDesktops[dmsIndex] && String(dmsDesktops[dmsIndex].id) === dmsDesktopId) {{
        dmsDesktop = dmsDesktops[dmsIndex];
        break;
    }}
}}
"""


def action_activate(window_id: str) -> str:
    return find_window_prelude(window_id) + """
if (dmsTarget) {
    if (dmsTarget.minimized === true) {
        dmsTarget.minimized = false;
    }
    workspace.activeWindow = dmsTarget;
}
"""


def action_minimize(window_id: str, minimized: bool) -> str:
    flag = "true" if minimized else "false"
    guard = "if (dmsTarget.minimizable === false) { dmsTarget = null; }\n" if minimized else ""
    return find_window_prelude(window_id) + guard + f"""
if (dmsTarget) {{
    dmsTarget.minimized = {flag};
}}
"""


def action_maximize(window_id: str, maximized: bool) -> str:
    flag = "true" if maximized else "false"
    return find_window_prelude(window_id) + f"""
if (dmsTarget) {{
    if (dmsTarget.maximizable === false && {flag}) {{
        // ignore maximizing fixed-size windows
    }} else if (typeof dmsTarget.setMaximize === "function") {{
        dmsTarget.setMaximize({flag}, {flag});
    }}
}}
"""


def action_fullscreen(window_id: str, fullscreen: bool) -> str:
    flag = "true" if fullscreen else "false"
    return find_window_prelude(window_id) + f"""
if (dmsTarget) {{
    dmsTarget.fullScreen = {flag};
}}
"""


def action_close(window_id: str) -> str:
    return find_window_prelude(window_id) + """
if (dmsTarget) {
    if (typeof dmsTarget.closeWindow === "function") {
        dmsTarget.closeWindow();
    } else {
        dmsTarget.minimized = true;
    }
}
"""


def action_move_desktop(window_id: str, desktop_id: str) -> str:
    return find_window_prelude(window_id) + find_desktop_prelude(desktop_id) + """
if (dmsTarget && dmsDesktop) {
    dmsTarget.desktops = [dmsDesktop];
}
"""


def action_all_desktops(window_id: str, on_all: bool) -> str:
    if on_all:
        body = "dmsTarget.onAllDesktops = true;"
    else:
        body = """
if (workspace.currentDesktop) {
    dmsTarget.desktops = [workspace.currentDesktop];
} else {
    dmsTarget.onAllDesktops = false;
}
"""
    return find_window_prelude(window_id) + f"""
if (dmsTarget) {{{body}
}}
"""


def action_switch_desktop(desktop_id: str, output_name: str) -> str:
    switch = """
var dmsOutput = null;
var dmsOutputName = """ + js_literal(output_name) + """;
if (dmsOutputName) {
    var dmsScreens = workspace.screens;
    for (var dmsIndex = 0; dmsIndex < dmsScreens.length; dmsIndex++) {
        if (dmsScreens[dmsIndex] && String(dmsScreens[dmsIndex].name) === dmsOutputName) {
            dmsOutput = dmsScreens[dmsIndex];
            break;
        }
    }
}
if (dmsDesktop) {
    if (dmsOutput && typeof workspace.setCurrentDesktopForScreen === "function") {
        workspace.setCurrentDesktopForScreen(dmsDesktop, dmsOutput);
    } else {
        workspace.currentDesktop = dmsDesktop;
    }
}
"""
    return find_desktop_prelude(desktop_id) + switch


def action_create_desktop(name: str) -> str:
    return f"""
var dmsDesktopName = {js_literal(name)};
workspace.createDesktop(workspace.desktops.length, dmsDesktopName);
"""


def action_rename_desktop(desktop_id: str, name: str) -> str:
    return find_desktop_prelude(desktop_id) + f"""
if (dmsDesktop) {{
    dmsDesktop.name = {js_literal(name)};
}}
"""


def action_remove_desktop(desktop_id: str) -> str:
    return find_desktop_prelude(desktop_id) + """
if (dmsDesktop && workspace.desktops.length > 1) {
    workspace.removeDesktop(dmsDesktop);
}
"""


def action_move_output(window_id: str, output_name: str) -> str:
    return find_window_prelude(window_id) + f"""
var dmsOutput = null;
var dmsOutputName = {js_literal(output_name)};
var dmsScreens = workspace.screens;
for (var dmsIndex = 0; dmsIndex < dmsScreens.length; dmsIndex++) {{
    if (dmsScreens[dmsIndex] && String(dmsScreens[dmsIndex].name) === dmsOutputName) {{
        dmsOutput = dmsScreens[dmsIndex];
        break;
    }}
}}
if (dmsTarget && dmsOutput && typeof workspace.sendClientToScreen === "function") {{
    workspace.sendClientToScreen(dmsTarget, dmsOutput);
}}
"""


class KWinManager:
    def __init__(self, bus: MessageBus, state_dir: Path):
        self.bus = bus
        self.state_dir = state_dir
        self.state_path = state_dir / "state.json"
        self.actions_dir = state_dir / "actions"
        self.script_path = state_dir / "kwin_script.js"
        self.source_script_path = HERE / "kwin_script.js"

        self.script_lock = asyncio.Lock()
        self.reload_event = asyncio.Event()
        self.script_loaded = False
        self.last_error = ""
        self.last_payload = None
        self.reload_requested = False
        self.transient_counter = 0
        self._kwin_state = ""

        state_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.actions_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        for stale in self.actions_dir.glob("*.js"):
            try:
                stale.unlink()
            except OSError:
                pass

        source = self.source_script_path.read_text(encoding="utf-8")
        tmp_script = state_dir / ".kwin_script.js.tmp"
        tmp_script.write_text(source, encoding="utf-8")
        os.replace(tmp_script, self.script_path)

        self._watch_kwin_owner()

    def _scripting_interface(self):
        proxy = self.bus.get_proxy_object(KWIN_BUS_NAME, KWIN_SCRIPTING_PATH, SCRIPTING_XML)
        return proxy.get_interface(KWIN_SCRIPTING_INTERFACE)

    def _script_interface(self, script_id: int):
        proxy = self.bus.get_proxy_object(
            KWIN_BUS_NAME,
            f"{KWIN_SCRIPTING_PATH}/Script{script_id}",
            SCRIPT_XML,
        )
        return proxy.get_interface(KWIN_SCRIPT_INTERFACE)

    def _watch_kwin_owner(self) -> None:
        proxy = self.bus.get_proxy_object("org.freedesktop.DBus", "/org/freedesktop/DBus", FDO_XML)
        fdo = proxy.get_interface("org.freedesktop.DBus")
        fdo.on_name_owner_changed(self._on_name_owner_changed)

    def _on_name_owner_changed(self, name: str, old_owner: str, new_owner: str) -> None:
        if name != KWIN_BUS_NAME:
            return
        if new_owner:
            self.reload_requested = True
            self.reload_event.set()
        else:
            self.script_loaded = False
            self.last_error = "KWin is not running"
            self.publish()
            self.reload_event.set()

    def current_state(self) -> dict:
        base = self.last_payload if isinstance(self.last_payload, dict) else {}
        desktops = base.get("desktops")
        outputs = base.get("outputs")
        windows = base.get("windows")
        return {
            "version": 1,
            "updatedAt": time.time(),
            "activeWindowId": str(base.get("activeWindowId", "")),
            "activeOutput": str(base.get("activeOutput", "")),
            "cursorOutput": str(base.get("cursorOutput", "")),
            "currentDesktop": str(base.get("currentDesktop", "")),
            "desktops": desktops if isinstance(desktops, list) else [],
            "outputs": outputs if isinstance(outputs, list) else [],
            "windows": windows if isinstance(windows, list) else [],
            "bridge": {
                "pid": os.getpid(),
                "scriptLoaded": bool(self.script_loaded),
                "error": self.last_error,
            },
        }

    def publish(self) -> None:
        write_json_atomic(self.state_path, self.current_state())

    def accept_snapshot(self, raw: str) -> None:
        try:
            payload = json.loads(raw)
        except (TypeError, ValueError) as exc:
            raise DBusError(ErrorType.INVALID_ARGS.value, f"invalid snapshot JSON: {exc}")
        if not isinstance(payload, dict):
            raise DBusError(ErrorType.INVALID_ARGS.value, "snapshot must be a JSON object")
        for key in ("desktops", "outputs", "windows"):
            if key in payload and not isinstance(payload[key], list):
                raise DBusError(ErrorType.INVALID_ARGS.value, f"snapshot '{key}' must be a list")
        self.last_payload = payload
        self.script_loaded = True
        self.last_error = ""
        self.publish()

    def _describe_error(self, exc: Exception) -> str:
        text = str(exc) or exc.__class__.__name__
        if "org.kde.KWin" in text or "not provided by any .service files" in text or "ServiceUnknown" in text:
            return "KWin is not running or its scripting interface is unavailable"
        return text

    async def unload_script(self) -> None:
        try:
            scripting = self._scripting_interface()
            if await scripting.call_is_script_loaded(SCRIPT_LABEL):
                await scripting.call_unload_script(SCRIPT_LABEL)
        except Exception:
            pass
        self.script_loaded = False

    async def _load_script_locked(self, force_unload: bool) -> bool:
        deadline = asyncio.get_running_loop().time() + 3.0
        last_exception = None

        if force_unload:
            await self.unload_script()
            await asyncio.sleep(0.15)

        while asyncio.get_running_loop().time() < deadline:
            try:
                scripting = self._scripting_interface()
                loaded = await scripting.call_is_script_loaded(SCRIPT_LABEL)
                if loaded:
                    # unloadScript destroys the Script with deleteLater; loading
                    # under the same label before KWin turns its event loop fails.
                    await scripting.call_unload_script(SCRIPT_LABEL)
                    await asyncio.sleep(0.1)
                    continue

                script_id = await scripting.call_load_script(str(self.script_path), SCRIPT_LABEL)
                if script_id >= 0:
                    await scripting.call_start()
                    self.script_loaded = True
                    self.last_error = ""
                    self.publish()
                    return True
            except Exception as exc:
                last_exception = exc
                break

            await asyncio.sleep(0.1)

        if last_exception is not None:
            self.last_error = self._describe_error(last_exception)
        else:
            self.last_error = "Timed out loading the KWin script"
        self.script_loaded = False
        self.publish()
        return False

    async def ensure_script(self) -> bool:
        async with self.script_lock:
            return await self._load_script_locked(force_unload=False)

    async def reload_script(self) -> bool:
        async with self.script_lock:
            self.reload_requested = False
            return await self._load_script_locked(force_unload=True)

    async def run_transient(self, source: str, label_prefix: str) -> None:
        async with self.script_lock:
            if not self.script_loaded:
                raise DBusError(
                    "dev.duxlabs.KWinBridge.NoScript",
                    "the KWin bridge script is not running",
                )

            self.transient_counter += 1
            label = f"dms-kwin-{label_prefix}-{os.getpid()}-{self.transient_counter}"
            path = self.actions_dir / f"{label}.js"
            path.write_text(source, encoding="utf-8")

            try:
                scripting = self._scripting_interface()
                script_id = -1
                for _ in range(3):
                    script_id = await scripting.call_load_script(str(path), label)
                    if script_id >= 0:
                        break
                    await asyncio.sleep(0.05)

                if script_id < 0:
                    raise DBusError(
                        "dev.duxlabs.KWinBridge.ScriptError",
                        "KWin refused to load the action script",
                    )

                try:
                    script = self._script_interface(script_id)
                    await script.call_run()
                finally:
                    try:
                        await scripting.call_unload_script(label)
                    except Exception:
                        pass
            except DBusError:
                raise
            except Exception as exc:
                log(f"action {label_prefix} failed: {exc}")
                raise DBusError(ErrorType.FAILED.value, self._describe_error(exc))
            finally:
                try:
                    path.unlink()
                except OSError:
                    pass

    async def supervisor(self, stop_event: asyncio.Event) -> None:
        while not stop_event.is_set():
            self.reload_event.clear()
            should_reload = self.reload_requested
            self.reload_requested = False

            if not self.script_loaded or should_reload:
                if self.script_loaded or should_reload:
                    ok = await self.reload_script()
                else:
                    ok = await self.ensure_script()
                if not ok:
                    await self._wait_event_or_stop(stop_event, 2.0)
                continue

            await self._wait_event_or_stop(stop_event, None)
            if stop_event.is_set():
                return

            if not self.script_loaded:
                continue
            if self.reload_event.is_set():
                self.reload_requested = True

    async def _wait_event_or_stop(self, stop_event: asyncio.Event, timeout):
        stop_wait = asyncio.create_task(stop_event.wait())
        reload_wait = asyncio.create_task(self.reload_event.wait())
        tasks = [stop_wait, reload_wait]
        try:
            done, pending = await asyncio.wait(
                tasks,
                timeout=timeout,
                return_when=asyncio.FIRST_COMPLETED,
            )
            for task in pending:
                task.cancel()
            await asyncio.gather(*pending, return_exceptions=True)
        finally:
            for task in tasks:
                if not task.done():
                    task.cancel()

    def request_reload(self) -> None:
        self.reload_requested = True
        self.reload_event.set()

    async def close(self) -> None:
        try:
            await asyncio.wait_for(self.unload_script(), timeout=1.5)
        except Exception:
            pass
        try:
            self.state_path.unlink()
        except OSError:
            pass


class Bridge(ServiceInterface):
    def __init__(self, manager: KWinManager):
        super().__init__(INTERFACE)
        self.manager = manager

    @method(name="Update")
    async def Update(self, payload: "s") -> None:
        try:
            self.manager.accept_snapshot(payload)
        except Exception as exc:
            log(f"ignored bridge snapshot: {exc}")

    @method(name="GetState")
    async def GetState(self) -> "s":
        return json.dumps(self.manager.current_state(), separators=(",", ":"))

    @method(name="Refresh")
    async def Refresh(self) -> None:
        self.manager.request_reload()

    async def _action(self, label, source):
        try:
            await self.manager.run_transient(source, label)
        except Exception as exc:
            log(f"action {label} failed: {exc}")

    @method(name="ActivateWindow")
    async def ActivateWindow(self, window_id: "s") -> None:
        await self._action("activate", action_activate(window_id))

    @method(name="MinimizeWindow")
    async def MinimizeWindow(self, window_id: "s", minimized: "b") -> None:
        await self._action("minimize", action_minimize(window_id, minimized))

    @method(name="MaximizeWindow")
    async def MaximizeWindow(self, window_id: "s", maximized: "b") -> None:
        await self._action("maximize", action_maximize(window_id, maximized))

    @method(name="FullscreenWindow")
    async def FullscreenWindow(self, window_id: "s", fullscreen: "b") -> None:
        await self._action("fullscreen", action_fullscreen(window_id, fullscreen))

    @method(name="CloseWindow")
    async def CloseWindow(self, window_id: "s") -> None:
        await self._action("close", action_close(window_id))

    @method(name="MoveWindowToDesktop")
    async def MoveWindowToDesktop(self, window_id: "s", desktop_id: "s") -> None:
        await self._action("move-desktop", action_move_desktop(window_id, desktop_id))

    @method(name="SetWindowOnAllDesktops")
    async def SetWindowOnAllDesktops(self, window_id: "s", on_all: "b") -> None:
        await self._action("all-desktops", action_all_desktops(window_id, on_all))

    @method(name="SwitchDesktop")
    async def SwitchDesktop(self, desktop_id: "s", output_name: "s") -> None:
        await self._action("switch-desktop", action_switch_desktop(desktop_id, output_name))

    @method(name="CreateDesktop")
    async def CreateDesktop(self, name: "s") -> None:
        await self._action("create-desktop", action_create_desktop(name))

    @method(name="RenameDesktop")
    async def RenameDesktop(self, desktop_id: "s", name: "s") -> None:
        await self._action("rename-desktop", action_rename_desktop(desktop_id, name))

    @method(name="RemoveDesktop")
    async def RemoveDesktop(self, desktop_id: "s") -> None:
        await self._action("remove-desktop", action_remove_desktop(desktop_id))

    @method(name="MoveWindowToOutput")
    async def MoveWindowToOutput(self, window_id: "s", output_name: "s") -> None:
        await self._action("move-output", action_move_output(window_id, output_name))


def die_with_parent() -> None:
    """Quickshell reaps a clean exit, but a killed parent would leave an orphan holding the bus name."""
    try:
        libc = ctypes.CDLL("libc.so.6", use_errno=True)
        pr_set_pdeathsig = 1
        libc.prctl(pr_set_pdeathsig, signal.SIGTERM)
    except Exception:
        pass


async def run_daemon() -> int:
    die_with_parent()
    state_dir = state_directory()

    bus = await MessageBus(bus_type=BusType.SESSION).connect()
    reply = await bus.request_name(BUS_NAME, NameFlag.DO_NOT_QUEUE)
    if reply != RequestNameReply.PRIMARY_OWNER:
        log("another KWin bridge already owns the bus name")
        bus.disconnect()
        return 1

    manager = KWinManager(bus, state_dir)
    bridge = Bridge(manager)
    bus.export(OBJECT_PATH, bridge)
    manager.publish()

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGTERM, signal.SIGINT):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    supervisor_task = asyncio.create_task(manager.supervisor(stop_event))
    try:
        await stop_event.wait()
    finally:
        supervisor_task.cancel()
        await asyncio.gather(supervisor_task, return_exceptions=True)
        await manager.close()
        bus.disconnect()
    return 0


def main() -> int:
    if len(sys.argv) > 1 and sys.argv[1] not in ("daemon", "run"):
        print(f"usage: {Path(__file__).name} [daemon]", file=sys.stderr)
        return 2
    try:
        return asyncio.run(run_daemon())
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
