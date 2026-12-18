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

  // Optional New Session capabilities (backward-compatible defaults for handoff #150)
  property bool showFavourites: false
  property var favouriteModels: []
  property var defaultThinkingByModel: ({})
  property string workspaceThinkingOverride: ""
  property bool showProviderErrors: false
  property bool allowSettingsShortcut: false

  property bool favouritesSelected: false
  property string modelSearchQuery: ""

  signal selectionChanged(var target)
  signal favouriteToggled(string instanceId, string modelSlug)
  signal thinkingSelected(string instanceId, string modelSlug, string thinkingId)
  signal openSettingsRequested()

  function findProviderById(instanceId) {
    var targetId = String(instanceId || "").trim()
    if (!targetId || !ProviderHelpers.isList(picker.providers)) return null
    for (var i = 0; i < picker.providers.length; i++) {
      var p = picker.providers[i]
      if (p && p.instanceId === targetId) return p
    }
    return null
  }

  readonly property var activeProvider: {
    if (!ProviderHelpers.isList(picker.providers) || picker.providers.length === 0) return null
    var matched = picker.findProviderById(picker.selectedInstanceId)
    if (matched) return matched
    return picker.providers[0]
  }

  readonly property string activeInstanceId: activeProvider ? String(activeProvider.instanceId || "") : ""
  readonly property bool selectedProviderMatchesActive: picker.selectedInstanceId !== "" && picker.selectedInstanceId === picker.activeInstanceId

  function makeModelRow(prov, item) {
    return {
      instanceId: String(prov.instanceId || ""),
      providerId: String(prov.providerId || ""),
      providerLabel: ProviderHelpers.formatProviderDisplayLabel(prov),
      provider: prov,
      slug: item.slug,
      label: item.label,
      name: item.name,
      isDefault: item.isDefault,
      thinkingLevels: item.thinkingLevels,
      defaultThinking: item.defaultThinking
    }
  }

  readonly property var resolvedFavouriteEntries: {
    if (!picker.showFavourites || !ProviderHelpers.isList(picker.favouriteModels) || !ProviderHelpers.isList(picker.providers)) {
      return []
    }
    var out = []
    for (var i = 0; i < picker.favouriteModels.length; i++) {
      var fav = picker.favouriteModels[i]
      if (!fav || !fav.instanceId || !fav.model) continue
      var prov = picker.findProviderById(fav.instanceId)
      if (!prov) continue
      var entry = ProviderHelpers.findModelEntry(prov, fav.model)
      if (!entry) continue
      out.push(picker.makeModelRow(prov, entry))
    }
    return out
  }

  readonly property var activeModels: {
    if (picker.showFavourites && picker.favouritesSelected) {
      return picker.resolvedFavouriteEntries
    }
    if (!picker.activeProvider) return []
    var prov = picker.activeProvider
    var list = ProviderHelpers.modelsForProvider(prov)
    var out = []
    for (var i = 0; i < list.length; i++) {
      out.push(picker.makeModelRow(prov, list[i]))
    }
    return out
  }

  readonly property bool showModelSearch: picker.activeModels.length > 6

  readonly property var filteredModels: {
    var q = picker.modelSearchQuery.trim().toLowerCase()
    if (!picker.showModelSearch || q === "") return picker.activeModels
    var out = []
    for (var i = 0; i < picker.activeModels.length; i++) {
      var m = picker.activeModels[i]
      if (!m) continue
      var hay = (String(m.label || "") + " " + String(m.name || "") + " " + String(m.slug || "") +
        (picker.favouritesSelected ? (" " + String(m.providerLabel || "")) : "")).toLowerCase()
      if (hay.indexOf(q) !== -1) {
        out.push(m)
      }
    }
    return out
  }

  readonly property var activeModelEntry: {
    if (picker.showFavourites && picker.favouritesSelected) {
      for (var f = 0; f < picker.resolvedFavouriteEntries.length; f++) {
        var favItem = picker.resolvedFavouriteEntries[f]
        if (favItem && favItem.instanceId === picker.selectedInstanceId && favItem.slug === picker.selectedModel) {
          return favItem
        }
      }
      return picker.resolvedFavouriteEntries.length > 0 ? picker.resolvedFavouriteEntries[0] : null
    }
    var provModels = picker.activeProvider ? ProviderHelpers.modelsForProvider(picker.activeProvider) : []
    if (!ProviderHelpers.isList(provModels) || provModels.length === 0) return null
    for (var i = 0; i < provModels.length; i++) {
      if (provModels[i] && provModels[i].slug === picker.selectedModel) {
        return provModels[i]
      }
    }
    for (var j = 0; j < provModels.length; j++) {
      if (provModels[j] && provModels[j].isDefault === true) {
        return provModels[j]
      }
    }
    return provModels[0]
  }

  readonly property bool selectedModelMatchesActive: {
    if (!picker.activeModelEntry || picker.selectedModel === "") return false
    if (picker.showFavourites && picker.favouritesSelected) {
      return picker.activeModelEntry.instanceId === picker.selectedInstanceId &&
        picker.activeModelEntry.slug === picker.selectedModel
    }
    return picker.selectedProviderMatchesActive && picker.activeModelEntry.slug === picker.selectedModel
  }

  readonly property var activeThinkingLevels: activeModelEntry && ProviderHelpers.isList(activeModelEntry.thinkingLevels)
    ? activeModelEntry.thinkingLevels
    : []

  readonly property real rowHeight: Commons.Style.space(26)
  readonly property real headerHeight: Commons.Style.space(22)
  readonly property real searchBarHeight: picker.showModelSearch ? Commons.Style.space(28) : 0
  readonly property real columnPadding: Commons.Style.space(4)
  readonly property int providerRowTotal: (ProviderHelpers.isList(picker.providers) ? picker.providers.length : 0) + (picker.showFavourites ? 1 : 0)
  readonly property int maxRowCount: Math.max(
    1,
    Math.min(
      picker.maxVisibleRows,
      Math.max(
        picker.providerRowTotal,
        picker.filteredModels.length,
        picker.activeThinkingLevels.length
      )
    )
  )
  readonly property real rowsBlockHeight: (picker.maxRowCount * picker.rowHeight) + Math.max(0, picker.maxRowCount - 1) + (picker.columnPadding * 2)
  readonly property real bodyHeight: picker.rowsBlockHeight + picker.searchBarHeight

  // Subtract 2px outer border margins + 2px for the two 1px vertical dividers
  readonly property real columnsWidth: Math.max(0, width - 4)
  readonly property real providerColWidth: Math.floor(columnsWidth * 0.34)
  readonly property real thinkingColWidth: Math.floor(columnsWidth * 0.24)
  readonly property real modelColWidth: Math.max(0, columnsWidth - providerColWidth - thinkingColWidth)

  implicitHeight: picker.headerHeight + 1 + picker.bodyHeight + 2
  radius: Commons.Style.space(6)
  color: Commons.Color.background
  border.width: 1
  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.22)
  clip: true

  function _scrollFlickToIndex(flick, idx) {
    if (!flick || idx < 0) return
    var step = picker.rowHeight + 1
    var itemTop = picker.columnPadding + (idx * step)
    var itemBottom = itemTop + picker.rowHeight
    var maxScroll = Math.max(0, flick.contentHeight - flick.height)
    if (maxScroll <= 0) {
      flick.contentY = 0
      return
    }
    if (itemTop < flick.contentY) {
      flick.contentY = Math.max(0, itemTop - picker.columnPadding)
    } else if (itemBottom > flick.contentY + flick.height) {
      flick.contentY = Math.min(maxScroll, itemBottom + picker.columnPadding - flick.height)
    }
  }

  function revealSelection() {
    if (!picker.visible) return
    var provIdx = -1
    if (picker.showFavourites && picker.favouritesSelected) {
      provIdx = 0
    } else if (ProviderHelpers.isList(picker.providers)) {
      for (var i = 0; i < picker.providers.length; i++) {
        if (picker.providers[i] && picker.providers[i].instanceId === picker.selectedInstanceId) {
          provIdx = i + (picker.showFavourites ? 1 : 0)
          break
        }
      }
    }
    picker._scrollFlickToIndex(providerColFlick, provIdx)

    var modelIdx = -1
    for (var m = 0; m < picker.filteredModels.length; m++) {
      var entry = picker.filteredModels[m]
      if (entry && entry.slug === picker.selectedModel && entry.instanceId === picker.selectedInstanceId) {
        modelIdx = m
        break
      }
    }
    picker._scrollFlickToIndex(modelColFlick, modelIdx)

    var thinkIdx = -1
    if (picker.selectedModelMatchesActive) {
      for (var t = 0; t < picker.activeThinkingLevels.length; t++) {
        if (picker.activeThinkingLevels[t] && picker.activeThinkingLevels[t].id === picker.selectedThinking) {
          thinkIdx = t
          break
        }
      }
    }
    picker._scrollFlickToIndex(thinkingColFlick, thinkIdx)
  }

  function _selectionInFavourites() {
    for (var i = 0; i < picker.resolvedFavouriteEntries.length; i++) {
      var fav = picker.resolvedFavouriteEntries[i]
      if (fav && fav.instanceId === picker.selectedInstanceId && fav.slug === picker.selectedModel) {
        return true
      }
    }
    return false
  }

  onVisibleChanged: {
    if (!picker.visible) {
      picker.modelSearchQuery = ""
    } else {
      if (picker.favouritesSelected && !picker._selectionInFavourites()) {
        picker.favouritesSelected = false
      }
      Qt.callLater(picker.revealSelection)
    }
  }
  onModelSearchQueryChanged: {
    if (modelSearchInput && modelSearchInput.text !== picker.modelSearchQuery) {
      modelSearchInput.text = picker.modelSearchQuery
    }
  }
  onSelectedInstanceIdChanged: if (picker.visible) Qt.callLater(picker.revealSelection)
  onSelectedModelChanged: if (picker.visible) Qt.callLater(picker.revealSelection)
  onSelectedThinkingChanged: if (picker.visible) Qt.callLater(picker.revealSelection)

  function emitTarget(provider, requestedModel, requestedThinking) {
    var target = ProviderHelpers.buildHandoffTarget(
      provider,
      requestedModel,
      requestedThinking,
      picker.defaultThinkingByModel,
      picker.workspaceThinkingOverride
    )
    if (!target) return
    picker.selectionChanged(target)
  }

  function selectFavourites() {
    if (!picker.showFavourites) return
    picker.favouritesSelected = true
    picker.modelSearchQuery = ""
    Qt.callLater(picker.revealSelection)
  }

  function _requestedThinkingForSwitch(instanceId, modelSlug, sameModel) {
    if (sameModel) return picker.selectedThinking
    if (picker.workspaceThinkingOverride.trim() !== "") return ""
    if (ProviderHelpers.savedDefaultThinking(picker.defaultThinkingByModel, instanceId, modelSlug) !== "") return ""
    return picker.selectedThinking
  }

  function selectProvider(provider) {
    if (!provider) return
    picker.favouritesSelected = false
    picker.modelSearchQuery = ""
    var defSlug = ProviderHelpers.defaultModelForProvider(provider)
    picker.emitTarget(provider, "", picker._requestedThinkingForSwitch(provider.instanceId, defSlug, false))
  }

  function selectModel(modelEntry) {
    if (!modelEntry) return
    var prov = modelEntry.provider || picker.activeProvider
    if (!prov) return
    var sameModel = prov.instanceId === picker.selectedInstanceId && modelEntry.slug === picker.selectedModel
    picker.emitTarget(prov, modelEntry.slug, picker._requestedThinkingForSwitch(prov.instanceId, modelEntry.slug, sameModel))
  }

  function selectThinking(levelId) {
    var prov = (picker.activeModelEntry && picker.activeModelEntry.provider)
      ? picker.activeModelEntry.provider
      : picker.activeProvider
    if (!prov || !picker.activeModelEntry) return
    picker.emitTarget(prov, picker.activeModelEntry.slug, levelId)
    picker.thinkingSelected(String(prov.instanceId || ""), String(picker.activeModelEntry.slug || ""), String(levelId || ""))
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
    property string tooltipText: ""
    property string providerIconId: ""
    property string leadingGlyph: ""
    property color leadingGlyphColor: Commons.Color.accent
    property bool selected: false
    property bool isError: false
    property bool showSettingsAction: false
    property string settingsActionObjectName: ""
    property string settingsActionMouseObjectName: ""
    property bool showStarAction: false
    property bool starred: false
    property string starObjectName: ""
    property string starMouseObjectName: ""
    property string mouseObjectName: ""
    signal activated()
    signal starClicked()
    signal settingsClicked()

    width: parent ? parent.width : 0
    height: picker.rowHeight
    radius: Commons.Style.space(4)
    color: optRow.selected
      ? Commons.Util.alpha(optRow.isError ? Commons.Color.urgent : Commons.Color.accent, 0.18)
      : (optMouse.containsMouse ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent")

    MouseArea {
      id: optMouse
      objectName: optRow.mouseObjectName
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: optRow.activated()
    }

    Row {
      anchors.left: parent.left
      anchors.right: trailingRow.left
      anchors.leftMargin: Commons.Style.space(6)
      anchors.rightMargin: Commons.Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Commons.Style.space(5)

      Text {
        visible: optRow.leadingGlyph !== ""
        anchors.verticalCenter: parent.verticalCenter
        text: optRow.leadingGlyph
        color: optRow.leadingGlyphColor
        font.family: picker.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      CompanionProviderIcon {
        visible: optRow.providerIconId !== ""
        providerId: optRow.providerIconId
        tintColor: optRow.isError
          ? Commons.Color.urgent
          : (optRow.selected ? Commons.Color.accent : Commons.Color.muted)
        iconSize: Commons.Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: rowLabelText
        width: {
          var used = 0
          if (optRow.leadingGlyph !== "") used += Commons.Style.space(12) + Commons.Style.space(5)
          if (optRow.providerIconId !== "") used += Commons.Style.space(12) + Commons.Style.space(5)
          return Math.max(0, parent.width - used)
        }
        anchors.verticalCenter: parent.verticalCenter
        text: optRow.label
        color: optRow.isError
          ? Commons.Color.urgent
          : (optRow.selected ? Commons.Color.foreground : Commons.Color.muted)
        font.family: picker.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: optRow.selected
        elide: Text.ElideRight
        maximumLineCount: 1
      }
    }

    Row {
      id: trailingRow
      anchors.right: parent.right
      anchors.rightMargin: Commons.Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Commons.Style.space(2)

      Text {
        visible: optRow.isError
        anchors.verticalCenter: parent.verticalCenter
        text: "⚠"
        color: Commons.Color.urgent
        font.family: picker.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      Rectangle {
        visible: optRow.showSettingsAction
        objectName: optRow.settingsActionObjectName
        width: Commons.Style.space(20)
        height: Commons.Style.space(20)
        radius: Commons.Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        color: settingsActionMouse.containsMouse
          ? Commons.Util.alpha(Commons.Color.urgent, 0.22)
          : Commons.Util.alpha(Commons.Color.urgent, 0.1)

        Text {
          anchors.centerIn: parent
          text: "\uf013"
          color: Commons.Color.urgent
          font.family: picker.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        MouseArea {
          id: settingsActionMouse
          objectName: optRow.settingsActionMouseObjectName
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: function(mouse) {
            if (mouse) mouse.accepted = true
            optRow.settingsClicked()
          }
        }

        ToolTip.visible: settingsActionMouse.containsMouse
        ToolTip.delay: 250
        ToolTip.text: "Open Settings"
      }

      Rectangle {
        visible: optRow.showStarAction
        objectName: optRow.starObjectName
        width: Commons.Style.space(20)
        height: Commons.Style.space(20)
        radius: Commons.Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        color: starMouse.containsMouse
          ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
          : "transparent"

        Text {
          anchors.centerIn: parent
          text: optRow.starred ? "★" : "☆"
          color: optRow.starred ? Commons.Color.accent : Commons.Color.muted
          font.family: picker.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        MouseArea {
          id: starMouse
          objectName: optRow.starMouseObjectName
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: function(mouse) {
            if (mouse) mouse.accepted = true
            optRow.starClicked()
          }
        }
      }
    }

    ToolTip.visible: optMouse.containsMouse && (rowLabelText.truncated || optRow.tooltipText !== "")
    ToolTip.delay: 350
    ToolTip.text: optRow.tooltipText !== "" ? optRow.tooltipText : optRow.label
  }

  // Block clicks from falling through the popover to content underneath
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

      // Column 1: Provider (with optional ★ Favourites first)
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

          PickerOptionRow {
            visible: picker.showFavourites
            objectName: "modelPickerProvider___favourites__"
            mouseObjectName: "modelPickerProviderMouse___favourites__"
            leadingGlyph: "★"
            leadingGlyphColor: picker.favouritesSelected ? Commons.Color.accent : Commons.Color.muted
            label: "Favourites"
            selected: picker.showFavourites && picker.favouritesSelected
            onActivated: picker.selectFavourites()
          }

          Repeater {
            model: picker.providers

            PickerOptionRow {
              required property var modelData
              readonly property string itemInstanceId: modelData && modelData.instanceId ? String(modelData.instanceId) : ""
              readonly property bool itemErrored: picker.showProviderErrors && ProviderHelpers.isProviderErrorStatus(modelData)
              readonly property string itemErrorSummary: itemErrored ? ProviderHelpers.providerErrorSummary(modelData) : ""
              objectName: "modelPickerProvider_" + itemInstanceId
              mouseObjectName: "modelPickerProviderMouse_" + itemInstanceId
              providerIconId: modelData && modelData.providerId ? String(modelData.providerId) : ""
              label: ProviderHelpers.formatProviderDisplayLabel(modelData)
              tooltipText: itemErrored ? (label + " — " + itemErrorSummary) : ""
              selected: !picker.favouritesSelected && itemInstanceId !== "" && itemInstanceId === picker.selectedInstanceId
              isError: itemErrored
              showSettingsAction: itemErrored && picker.allowSettingsShortcut
              settingsActionObjectName: "modelPickerProviderSettings_" + itemInstanceId
              settingsActionMouseObjectName: "modelPickerProviderSettingsMouse_" + itemInstanceId
              onActivated: picker.selectProvider(modelData)
              onSettingsClicked: picker.openSettingsRequested()
            }
          }
        }
      }

      ColumnDivider {}

      // Column 2: Model (with optional search bar pinned above scroll area when > 6 models)
      Column {
        width: picker.modelColWidth
        height: parent.height
        spacing: 0

        Rectangle {
          id: modelSearchContainer
          objectName: "modelPickerSearchContainer"
          visible: picker.showModelSearch
          width: parent.width
          height: picker.searchBarHeight
          color: Commons.Util.alpha(Commons.Color.foreground, 0.03)

          Rectangle {
            anchors.fill: parent
            anchors.margins: Commons.Style.space(3)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.background, 0.8)
            border.width: 1
            border.color: modelSearchInput.activeFocus
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.16)

            TextInput {
              id: modelSearchInput
              objectName: "modelPickerSearchInput"
              anchors.fill: parent
              anchors.leftMargin: Commons.Style.space(6)
              anchors.rightMargin: Commons.Style.space(6)
              verticalAlignment: TextInput.AlignVCenter
              color: Commons.Color.foreground
              font.family: picker.uiFont
              font.pixelSize: Commons.Style.font.caption
              clip: true
              onTextEdited: picker.modelSearchQuery = text

              Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                text: picker.favouritesSelected ? "Search favourites…" : "Search models…"
                color: Commons.Color.muted
                font.family: picker.uiFont
                font.pixelSize: Commons.Style.font.caption
                elide: Text.ElideRight
                visible: modelSearchInput.text.length === 0
              }
            }
          }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
          }
        }

        Flickable {
          id: modelColFlick
          objectName: "modelPickerModelColumn"
          width: parent.width
          height: Math.max(0, parent.height - picker.searchBarHeight)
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

            Text {
              objectName: "modelPickerEmptyModelsText"
              visible: picker.filteredModels.length === 0
              width: parent.width
              height: picker.rowHeight
              verticalAlignment: Text.AlignVCenter
              leftPadding: Commons.Style.space(6)
              rightPadding: Commons.Style.space(6)
              text: picker.modelSearchQuery.trim() !== ""
                ? "No matching models"
                : (picker.favouritesSelected ? "Star models to pin them" : "No models")
              color: Commons.Color.muted
              font.family: picker.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.italic: true
              elide: Text.ElideRight
            }

            Repeater {
              model: picker.filteredModels

              PickerOptionRow {
                required property var modelData
                readonly property string itemSlug: modelData && modelData.slug ? String(modelData.slug) : ""
                readonly property string itemInstId: modelData && modelData.instanceId ? String(modelData.instanceId) : ""
                readonly property bool itemStarred: picker.showFavourites && ProviderHelpers.isFavouriteModel(picker.favouriteModels, itemInstId, itemSlug)
                objectName: "modelPickerModel_" + itemSlug
                mouseObjectName: "modelPickerModelMouse_" + itemSlug
                providerIconId: picker.favouritesSelected && modelData && modelData.providerId ? String(modelData.providerId) : ""
                label: modelData && modelData.label ? String(modelData.label) : itemSlug
                tooltipText: picker.favouritesSelected && modelData && modelData.providerLabel
                  ? (modelData.providerLabel + " · " + (modelData.name || label))
                  : (modelData && modelData.name && modelData.name !== label ? String(modelData.name) : "")
                selected: itemSlug !== "" && itemSlug === picker.selectedModel && itemInstId === picker.selectedInstanceId
                showStarAction: picker.showFavourites && itemInstId !== "" && itemSlug !== ""
                starred: itemStarred
                starObjectName: "modelPickerStar_" + itemInstId + "_" + itemSlug
                starMouseObjectName: "modelPickerStarMouse_" + itemInstId + "_" + itemSlug
                onActivated: picker.selectModel(modelData)
                onStarClicked: picker.favouriteToggled(itemInstId, itemSlug)
              }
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
