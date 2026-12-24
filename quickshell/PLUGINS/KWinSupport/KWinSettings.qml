import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root

    pluginId: "kwinSupport"

    property string newVariantMode: "workspaces"

    readonly property bool connected: KWinService.bridgeReady
    readonly property string statusColor: root.connected ? Theme.success : (KWinService.statusError ? Theme.error : Theme.outline)
    readonly property string statusText: {
        if (KWinService.bridgeReady) {
            const parts = [
                I18n.trFor("kwinSupport", "Connected"),
                I18n.trFor("kwinSupport", "%1 windows").arg(KWinService.windows.length),
                I18n.trFor("kwinSupport", "%1 workspaces").arg(KWinService.desktops.length)
            ];
            return parts.join(" • ");
        }
        if (KWinService.statusError)
            return KWinService.statusError;
        if (KWinService.bridgeRunning)
            return I18n.trFor("kwinSupport", "Starting KWin bridge…");
        return I18n.trFor("kwinSupport", "Bridge is not running");
    }

    function modeLabel(mode) {
        switch (mode) {
        case "focused":
            return I18n.trFor("kwinSupport", "Focused window");
        case "windows":
            return I18n.trFor("kwinSupport", "Running windows");
        default:
            return I18n.trFor("kwinSupport", "Workspaces");
        }
    }

    function variantMode(variant) {
        if (!variant)
            return "workspaces";
        return variant.mode || "workspaces";
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "KWin Support")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Workspace switching, window tracking and window actions for KWin. The bridge runs a KWin script and a small Python helper; Dux itself is unchanged.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StyledRect {
        width: parent.width
        height: statusColumn.implicitHeight + Theme.spacingL * 2
        radius: Theme.cornerRadius
        color: Theme.chipSurface

        Column {
            id: statusColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.spacingL
            spacing: Theme.spacingS

            Row {
                spacing: Theme.spacingS

                Rectangle {
                    width: 10
                    height: 10
                    radius: 5
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.statusColor
                }

                StyledText {
                    text: root.statusText
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Theme.fontWeightMedium
                    color: Theme.surfaceText
                    wrapMode: Text.WordWrap
                    width: Math.min(implicitWidth, statusColumn.width - 20)
                }
            }

            StyledText {
                visible: KWinService.statusError.length > 0 && root.connected
                width: parent.width
                text: KWinService.statusError
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.error
                wrapMode: Text.WordWrap
            }

            Row {
                spacing: Theme.spacingS

                DButton {
                    text: I18n.trFor("kwinSupport", "Reload KWin script")
                    iconName: "refresh"
                    variant: "tonal"
                    buttonHeight: Theme.buttonHeightXS
                    enabled: KWinService.bridgeRunning
                    onClicked: KWinService.refresh()
                }
            }
        }
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Bar widget")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
        topPadding: Theme.spacingS
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Add the KWin Support widget to your bar in Settings → Appearance → Bar Layout. It replaces the stock workspace switcher, focused window, or running apps widget on KWin.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    SelectionSetting {
        settingKey: "widgetMode"
        label: I18n.trFor("kwinSupport", "Widget mode")
        description: I18n.trFor("kwinSupport", "What the default widget instance shows. Variants below can use other modes at the same time.")
        options: [
            {
                "label": I18n.trFor("kwinSupport", "Workspaces"),
                "value": "workspaces"
            },
            {
                "label": I18n.trFor("kwinSupport", "Focused window"),
                "value": "focused"
            },
            {
                "label": I18n.trFor("kwinSupport", "Running windows"),
                "value": "windows"
            }
        ]
        defaultValue: "workspaces"
    }

    ToggleSetting {
        settingKey: "showWorkspaceNames"
        label: I18n.trFor("kwinSupport", "Show workspace names")
        description: I18n.trFor("kwinSupport", "Show desktop names in the workspace pill. When off, only the active workspace expands to its number.")
        defaultValue: true
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Widget variants")
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
        topPadding: Theme.spacingS
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Create extra widget entries with a fixed mode, for example a workspace switcher and a focused-window pill in the same bar.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StyledRect {
        width: parent.width
        height: variantsColumn.implicitHeight + Theme.spacingL * 2
        radius: Theme.cornerRadius
        color: Theme.chipSurface

        Column {
            id: variantsColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.spacingL
            spacing: Theme.spacingM

            RowLayout {
                width: parent.width
                spacing: Theme.spacingS

                DTextField {
                    id: variantNameField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 80
                    placeholderText: I18n.trFor("kwinSupport", "Variant name")
                }

                DDropdown {
                    Layout.preferredWidth: Math.min(180, Math.round(variantsColumn.width * 0.4))
                    Layout.alignment: Qt.AlignVCenter
                    text: ""
                    description: ""
                    options: [
                        I18n.trFor("kwinSupport", "Workspaces"),
                        I18n.trFor("kwinSupport", "Focused window"),
                        I18n.trFor("kwinSupport", "Running windows")
                    ]
                    optionValues: ["workspaces", "focused", "windows"]
                    currentValue: root.newVariantMode
                    onValueChanged: value => root.newVariantMode = value
                }

                DButton {
                    Layout.alignment: Qt.AlignVCenter
                    text: I18n.trFor("kwinSupport", "Add")
                    buttonHeight: Theme.buttonHeightXS
                    enabled: variantNameField.text.trim().length > 0
                    onClicked: {
                        const name = variantNameField.text.trim();
                        if (!name)
                            return;
                        root.createVariant(name, {
                            "mode": root.newVariantMode
                        });
                        variantNameField.text = "";
                        ToastService.showInfo(I18n.trFor("kwinSupport", "Variant created: %1").arg(name));
                    }
                }
            }

            StyledText {
                visible: root.variants.length === 0
                width: parent.width
                text: I18n.trFor("kwinSupport", "No widget variants yet.")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }

            Repeater {
                model: root.variants

                delegate: Rectangle {
                    required property var modelData

                    width: variantsColumn.width
                    height: 44
                    radius: Theme.cornerRadiusS
                    color: Theme.chipSurfaceNested

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spacingM
                        anchors.rightMargin: Theme.spacingXS
                        spacing: Theme.spacingS

                        StyledText {
                            Layout.fillWidth: true
                            text: modelData.name || I18n.trFor("kwinSupport", "Unnamed")
                            font.pixelSize: Theme.fontSizeMedium
                            color: Theme.surfaceText
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        StyledText {
                            text: root.modeLabel(root.variantMode(modelData))
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }

                        KWinRowIconButton {
                            Layout.alignment: Qt.AlignVCenter
                            iconName: "delete"
                            danger: true
                            tooltip: I18n.trFor("kwinSupport", "Remove variant")
                            onClicked: root.removeVariant(modelData.id)
                        }
                    }
                }
            }
        }
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Windows in stock widgets")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
        topPadding: Theme.spacingS
    }

    ToggleSetting {
        settingKey: "syncStockWidgets"
        label: I18n.trFor("kwinSupport", "Sync windows into built-in widgets")
        description: I18n.trFor("kwinSupport", "Lets the stock Dock, Running apps widget, Control Center, and Process List see KWin windows and minimize, maximize, or close them.")
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "wrapDesktops"
        label: I18n.trFor("kwinSupport", "Wrap workspaces")
        description: I18n.trFor("kwinSupport", "Scrolling past the last workspace loops back to the first.")
        defaultValue: true
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "Window launcher")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.surfaceText
        topPadding: Theme.spacingS
    }

    StringSetting {
        settingKey: "trigger"
        label: I18n.trFor("kwinSupport", "Trigger")
        description: I18n.trFor("kwinSupport", "Type this in the launcher to search KWin windows and focus, minimize, or close them.")
        placeholder: "!"
        defaultValue: "!"
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("kwinSupport", "The bridge uses Python 3 and KWin's scripting D-Bus interface. Window thumbnails, screen capture, and KWin's own overview are not available through this plugin.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
        topPadding: Theme.spacingS
    }
}
