import QtQuick
import Quickshell
import qs.Common
import qs.Services

QtObject {
    function check(done) {
        if (CompositorService.isKwin) {
            checkPython(done);
            return;
        }

        const script = [
            "if pgrep -x kwin_wayland >/dev/null 2>&1; then exit 0; fi",
            "case \"${XDG_CURRENT_DESKTOP:-}\" in",
            "  *[Kk][Dd][Ee]*|*[Pp][Ll][Aa][Ss][Mm][Aa]*) exit 0 ;;",
            "esac",
            "[ -n \"${KDE_FULL_SESSION:-}\" ] && exit 0",
            "exit 1"
        ].join("\n");

        Proc.runCommand("kwinSupport.compositorCheck", ["sh", "-c", script], (output, code) => {
            if (code === 0) {
                checkPython(done);
                return;
            }
            done({
                "title": I18n.trFor("kwinSupport", "KWin is not running"),
                "details": I18n.trFor("kwinSupport", "KWin Support only works in a KDE Plasma Wayland session running KWin.")
            });
        });
    }

    function checkPython(done) {
        Proc.runCommand("kwinSupport.pythonCheck", ["sh", "-c", "command -v python3 >/dev/null 2>&1"], (output, code) => {
            if (code === 0) {
                done(null);
                return;
            }
            done({
                "title": I18n.trFor("kwinSupport", "python3 is required"),
                "details": I18n.trFor("kwinSupport", "The KWin bridge is a small Python 3 helper that runs the KWin script and D-Bus service. Install python3 (for example the python3 package) and enable the plugin again.")
            });
        });
    }
}
