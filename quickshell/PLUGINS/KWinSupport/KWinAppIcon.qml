import QtQuick
import qs.Common
import qs.DCommon.Widgets

Item {
    id: root

    property string source: ""
    property int iconSize: 20
    property string fallbackIcon: "application-x-executable"
    property color fallbackColor: Theme.widgetIconColor

    implicitWidth: iconSize
    implicitHeight: iconSize

    Image {
        id: image
        anchors.fill: parent
        source: root.source
        sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        asynchronous: true
        visible: status === Image.Ready
    }

    DIcon {
        anchors.centerIn: parent
        visible: !image.visible
        name: root.fallbackIcon
        size: root.iconSize
        color: root.fallbackColor
    }
}
