# KWin Support

A Dux Modular Shell plugin that adds KWin support without rebuilding Dux or
patching the shell core. It works on stock DMS installations.

## What it does

- Tracks KWin virtual desktops and windows through a KWin script and a small
  bundled Python bridge.
- Adds a KWin-aware bar widget with three modes:
  - **Workspaces** — desktop pills with click-to-switch, wheel scrolling, and a
    popout to add, rename, remove, and inspect workspaces and their windows.
  - **Focused window** — shows the focused app and title; its popout lists open
    windows with focus, minimize/restore, and close actions.
  - **Running windows** — a row/column of running app icons. Left click
    activates or minimizes, middle click closes.
- Adds a launcher provider. Type `!` (configurable in plugin settings) to
  search KWin windows and focus, minimize, maximize, fullscreen, or close them.
- Optionally syncs KWin windows into DMS's stock widgets (`CompositorService.sortedToplevels`),
  so the stock Dock, Running apps widget, Control Center, and Process List show
  KWin windows and can activate, minimize, and close them. This is on by
  default and can be disabled in plugin settings.

## Install

No compilation is required. Pick either method:

```sh
# Run from the root of the Dux checkout
./quickshell/PLUGINS/KWinSupport/install.sh
```

The installer copies the plugin to `~/.config/dms/plugins/kwinSupport` (or
`$XDG_CONFIG_HOME/dms/plugins/kwinSupport`). To copy it by hand instead:

```sh
mkdir -p ~/.config/dms/plugins
rm -rf ~/.config/dms/plugins/kwinSupport
cp -R quickshell/PLUGINS/KWinSupport ~/.config/dms/plugins/kwinSupport
```

Then restart DMS if it is already running and enable **KWin Support** in
**Settings → Plugins**. The startup check verifies that KWin is running and
`python3` is available on `PATH`.

### Use it in the bar

Open **Settings → Appearance → Bar Layout** and add **KWin Support** (or a
variant). For an easy replacement of the stock widgets, remove the stock
**Workspace switcher**, **Focused window**, or **Running apps** widget from the
bar and add **KWin Support** with the matching mode.

To show more than one mode at once, create **widget variants** in the plugin
settings (for example a Workspaces variant and a Focused window variant). Each
variant appears as its own entry in the widget picker.

## Requirements

- KWin 6 on Wayland with the standard KWin scripting D-Bus interface
  (`org.kde.KWin`).
- `python3` (standard on desktop Linux installations).
- No extra Python packages: the bundled `bridge/vendor/dbus_next` is the pure
  Python MIT-licensed `dbus-next` library, vendored so the plugin works offline.

## How it works

- `bridge/kwin_bridge.py` owns `dev.duxlabs.KWinBridge` on the session bus and
  loads `bridge/kwin_script.js` into KWin through `org.kde.KWin.Scripting`.
- The KWin script watches window, desktop, output, and focus changes and pushes
  a compact JSON snapshot to the bridge over `callDBus`. The bridge writes the
  snapshot atomically to `$XDG_RUNTIME_DIR/dms-kwin-support/state.json`.
- Window actions are short-lived KWin scripts loaded, run, and unloaded through
  the same scripting interface. This is the standard way to control windows on
  KWin from outside the compositor process.
- `KWinService.qml` reads the snapshot with `FileView` and calls the bridge
  through the stock DMS D-Bus IPC bridge (`DMSService.dbusCall`). All plugin
  surfaces share this singleton.

## Limitations

- KWin does not expose `wlr-foreign-toplevel-management`, `ext-foreign-toplevel-list`,
  or `ext-workspace-v1`, so DMS's built-in workspace switcher, built-in focused
  window widget, and native overview cannot see KWin state. Replace those bar
  widgets with KWin Support's Workspaces and Focused window modes. The stock
  window sync feeds the Dock, Running apps widget, Control Center, and Process
  List, but its workspace filter stays inactive on KWin.
- Window thumbnails and screen capture need a screencopy protocol KWin does not
  expose; this plugin does not add those.
- KWin desktop switching uses `workspace.setCurrentDesktopForScreen` when
  available (per-output desktops) and falls back to `workspace.currentDesktop`.
- The bridge is a background Python process owned by the plugin daemon; it exits
  with DMS and unloads its KWin script on exit.

## Tests

```sh
cd quickshell/PLUGINS/KWinSupport
node --test tests/*.test.mjs
dbus-run-session -- python3 tests/test_bridge.py
```

The Node tests exercise the snapshot/stock-widget model and the KWin script
against a mocked KWin scripting environment. The Python test runs the bridge
under a private session bus against a mock KWin service and covers script
loading, snapshots, actions, reload, KWin restart, and cleanup.
