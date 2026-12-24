import QtQuick
import qs.Common
import qs.DCommon.Widgets

Item {
    id: root

    property string iconName: ""
    property string tooltip: ""
    property bool danger: false

    signal clicked

    implicitWidth: 28
    implicitHeight: 28
    opacity: enabled ? 1 : 0.4

    DIcon {
        anchors.centerIn: parent
        name: root.iconName
        size: Theme.iconSizeSmall
        color: root.danger ? Theme.error : Theme.surfaceVariantText
    }

    StateLayer {
        anchors.fill: parent
        enabled: root.enabled
        disabled: !root.enabled
        stateColor: root.danger ? Theme.error : Theme.surfaceText
        tooltipText: root.tooltip
        onClicked: root.clicked()
    }
}
