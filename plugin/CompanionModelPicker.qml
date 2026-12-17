import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

// Reusable compact three-column Provider / Model / Thinking selector shared by
// Context handoff (#150) and New Session (#127).
Rectangle {
  id: picker
  objectName: "modelPickerPopover"

  property var providers: []
  property string selectedInstanceId: ""
  property string selectedModel: ""
  property string selectedThinking: ""
  property int maxVisibleRows: 6
  property string uiFont: Commons.Style.font.family

  signal selectionChanged(var target)

  readonly property var activeProvider: {
    if (!ProviderHelpers.isList(picker.providers) || picker.providers.length === 0) return null
    for (var i = 0; i < picker.providers.length; i++) {
      var p = picker.providers[i]
      if (p && p.instanceId === picker.selectedInstanceId) return p
    }
    return picker.providers[0]
  }

  readonly property string activeInstanceId: activeProvider ? String(activeProvider.instanceId || "") : ""
  readonly property var activeModels: activeProvider ? ProviderHelpers.modelsForProvider(activeProvider) : []
  readonly property bool selectedProviderMatchesActive: picker.selectedInstanceId !== "" && picker.selectedInstanceId === picker.activeInstanceId

  readonly property var activeModelEntry: {
    if (!ProviderHelpers.isList(picker.activeModels) || picker.activeModels.length === 0) return null
    for (var i = 0; i < picker.activeModels.length; i++) {
      if (picker.activeModels[i] && picker.activeModels[i].slug === picker.selectedModel) {
        return picker.activeModels[i]
      }
    }
    for (var j = 0; j < picker.activeModels.length; j++) {
      if (picker.activeModels[j] && picker.activeModels[j].isDefault === true) {
        return picker.activeModels[j]
      }
    }
    return picker.activeModels[0]
  }

  readonly property bool selectedModelMatchesActive: picker.selectedProviderMatchesActive
    && picker.activeModelEntry !== null
    && picker.selectedModel !== ""
    && picker.activeModelEntry.slug === picker.selectedModel

  readonly property var activeThinkingLevels: activeModelEntry && ProviderHelpers.isList(activeModelEntry.thinkingLevels)
    ? activeModelEntry.thinkingLevels
    : []

  readonly property real rowHeight: Commons.Style.space(26)
  readonly property real headerHeight: Commons.Style.space(22)
  readonly property real columnPadding: Commons.Style.space(4)
  readonly property int maxRowCount: Math.max(
    1,
    Math.min(
      picker.maxVisibleRows,
      Math.max(
        ProviderHelpers.isList(picker.providers) ? picker.providers.length : 0,
        ProviderHelpers.isList(picker.activeModels) ? picker.activeModels.length : 0,
        ProviderHelpers.isList(picker.activeThinkingLevels) ? picker.activeThinkingLevels.length : 0
      )
    )
  )
  readonly property real bodyHeight: (picker.maxRowCount * picker.rowHeight) + (picker.columnPadding * 2)

  // Subtract 2px outer border margins + 2px for the two 1px vertical dividers
  readonly property real columnsWidth: Math.max(0, width - 4)
  readonly property real providerColWidth: Math.floor(columnsWidth * 0.34)
  readonly property real thinkingColWidth: Math.floor(columnsWidth * 0.26)
  readonly property real modelColWidth: Math.max(0, columnsWidth - providerColWidth - thinkingColWidth)

  implicitHeight: picker.headerHeight + 1 + picker.bodyHeight + 2
  radius: Commons.Style.space(6)
  color: Commons.Color.background
  border.width: 1
  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.22)
  clip: true

  function emitTarget(provider, requestedModel, requestedThinking) {
    var target = ProviderHelpers.buildHandoffTarget(provider, requestedModel, requestedThinking)
    if (!target) return
    picker.selectionChanged(target)
  }

  function selectProvider(provider) {
    if (!provider) return
    picker.emitTarget(provider, "", picker.selectedThinking)
  }

  function selectModel(modelEntry) {
    if (!picker.activeProvider || !modelEntry) return
    picker.emitTarget(picker.activeProvider, modelEntry.slug, picker.selectedThinking)
  }

  function selectThinking(levelId) {
    if (!picker.activeProvider || !picker.activeModelEntry) return
    picker.emitTarget(picker.activeProvider, picker.activeModelEntry.slug, levelId)
  }

  component ColumnDivider: Rectangle {
    width: 1
    height: parent ? parent.height : 0
    color: Commons.Util.alpha(Commons.Color.foreground, 0.12)
  }

  component PickerColumnHeader: Item {
    id: hdr
    property string title: ""
    property string labelObjectName: ""
    height: picker.headerHeight

    Text {
      objectName: hdr.labelObjectName
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: Commons.Style.space(8)
      anchors.rightMargin: Commons.Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      text: hdr.title
      color: Commons.Color.muted
      font.family: picker.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
      elide: Text.ElideRight
    }
  }

  component PickerOptionRow: Rectangle {
    id: optRow
    property string label: ""
    property string providerIconId: ""
    property bool selected: false
    property string mouseObjectName: ""
    signal activated()

    width: parent ? parent.width : 0
    height: picker.rowHeight
    radius: Commons.Style.space(4)
    color: optRow.selected
      ? Commons.Util.alpha(Commons.Color.accent, 0.18)
      : (optMouse.containsMouse ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent")

    Row {
      anchors.fill: parent
      anchors.leftMargin: Commons.Style.space(6)
      anchors.rightMargin: Commons.Style.space(6)
      spacing: Commons.Style.space(5)

      CompanionProviderIcon {
        visible: optRow.providerIconId !== ""
        providerId: optRow.providerIconId
        tintColor: optRow.selected ? Commons.Color.accent : Commons.Color.muted
        iconSize: Commons.Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        width: optRow.providerIconId !== ""
          ? Math.max(0, parent.width - Commons.Style.space(12) - Commons.Style.space(5))
          : parent.width
        anchors.verticalCenter: parent.verticalCenter
        text: optRow.label
        color: optRow.selected ? Commons.Color.foreground : Commons.Color.muted
        font.family: picker.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: optRow.selected
        elide: Text.ElideRight
        maximumLineCount: 1
      }
    }

    MouseArea {
      id: optMouse
      objectName: optRow.mouseObjectName
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: optRow.activated()
    }
  }

  // Block clicks from falling through the popover to chat history underneath
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onPressed: function(mouse) { mouse.accepted = true }
  }

  Column {
    anchors.fill: parent
    anchors.margins: 1
    spacing: 0

    // Fixed column headers
    Rectangle {
      width: parent.width
      height: picker.headerHeight
      color: Commons.Util.alpha(Commons.Color.foreground, 0.04)

      Row {
        anchors.fill: parent
        spacing: 0

        PickerColumnHeader {
          width: picker.providerColWidth
          title: "Provider"
          labelObjectName: "modelPickerHeaderProvider"
        }

        ColumnDivider {}

        PickerColumnHeader {
          width: picker.modelColWidth
          title: "Model"
          labelObjectName: "modelPickerHeaderModel"
        }

        ColumnDivider {}

        PickerColumnHeader {
          width: picker.thinkingColWidth
          title: "Thinking"
          labelObjectName: "modelPickerHeaderThinking"
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.12)
    }

    // Three independently scrollable columns
    Row {
      width: parent.width
      height: picker.bodyHeight
      spacing: 0

      // Column 1: Provider
      Flickable {
        id: providerColFlick
        objectName: "modelPickerProviderColumn"
        width: picker.providerColWidth
        height: parent.height
        contentWidth: width
        contentHeight: providerColContent.implicitHeight + (picker.columnPadding * 2)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: providerColContent
          x: picker.columnPadding
          y: picker.columnPadding
          width: parent.width - (picker.columnPadding * 2)
          spacing: 1

          Repeater {
            model: picker.providers

            PickerOptionRow {
              required property var modelData
              readonly property string itemInstanceId: modelData && modelData.instanceId ? String(modelData.instanceId) : ""
              objectName: "modelPickerProvider_" + itemInstanceId
              mouseObjectName: "modelPickerProviderMouse_" + itemInstanceId
              providerIconId: modelData && modelData.providerId ? String(modelData.providerId) : ""
              label: ProviderHelpers.formatProviderDisplayLabel(modelData)
              selected: itemInstanceId !== "" && itemInstanceId === picker.selectedInstanceId
              onActivated: picker.selectProvider(modelData)
            }
          }
        }
      }

      ColumnDivider {}

      // Column 2: Model
      Flickable {
        id: modelColFlick
        objectName: "modelPickerModelColumn"
        width: picker.modelColWidth
        height: parent.height
        contentWidth: width
        contentHeight: modelColContent.implicitHeight + (picker.columnPadding * 2)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: modelColContent
          x: picker.columnPadding
          y: picker.columnPadding
          width: parent.width - (picker.columnPadding * 2)
          spacing: 1

          Repeater {
            model: picker.activeModels

            PickerOptionRow {
              required property var modelData
              readonly property string itemSlug: modelData && modelData.slug ? String(modelData.slug) : ""
              objectName: "modelPickerModel_" + itemSlug
              mouseObjectName: "modelPickerModelMouse_" + itemSlug
              label: modelData && modelData.label ? String(modelData.label) : itemSlug
              selected: itemSlug !== "" && itemSlug === picker.selectedModel && picker.selectedProviderMatchesActive
              onActivated: picker.selectModel(modelData)
            }
          }
        }
      }

      ColumnDivider {}

      // Column 3: Thinking
      Flickable {
        id: thinkingColFlick
        objectName: "modelPickerThinkingColumn"
        width: picker.thinkingColWidth
        height: parent.height
        contentWidth: width
        contentHeight: thinkingColContent.implicitHeight + (picker.columnPadding * 2)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: thinkingColContent
          x: picker.columnPadding
          y: picker.columnPadding
          width: parent.width - (picker.columnPadding * 2)
          spacing: 1

          Text {
            objectName: "modelPickerThinkingUnsupported"
            visible: picker.activeThinkingLevels.length === 0
            width: parent.width
            height: picker.rowHeight
            verticalAlignment: Text.AlignVCenter
            leftPadding: Commons.Style.space(6)
            rightPadding: Commons.Style.space(6)
            text: "None"
            color: Commons.Color.muted
            font.family: picker.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.italic: true
            elide: Text.ElideRight
          }

          Repeater {
            model: picker.activeThinkingLevels

            PickerOptionRow {
              required property var modelData
              readonly property string itemId: modelData && modelData.id ? String(modelData.id) : ""
              objectName: "modelPickerThinking_" + itemId
              mouseObjectName: "modelPickerThinkingMouse_" + itemId
              label: modelData && modelData.label ? String(modelData.label) : itemId
              selected: itemId !== "" && itemId === picker.selectedThinking && picker.selectedModelMatchesActive
              onActivated: picker.selectThinking(itemId)
            }
          }
        }
      }
    }
  }
}
