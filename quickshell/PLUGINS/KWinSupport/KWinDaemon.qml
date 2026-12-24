import QtQuick
import qs.Services
import qs.Modules.Plugins

QtObject {
    id: root

    property string pluginId: "kwinSupport"
    property var pluginService: null

    Component.onCompleted: KWinService.start()
    Component.onDestruction: KWinService.stop()
}
