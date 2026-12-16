import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property string uiFont: Commons.Style.font.family
  property bool expanded: false
  property bool submitting: false
  property string errorMessage: ""

  property string selectedPreset: "smooth-arcade"
  property string customArtStyle: "16-bit-sprite"
  property int customFrameSize: 64
  property int customFps: 16
  property string customRowSet: "extended-10+"
  property bool seedFromOmarchyTheme: false

  readonly property alias promptText: promptInput.text
  readonly property alias displayNameText: nameInput.text

  signal generateRequested(var payload, var onResult)

  component OptionChip: CompanionAvatarPill {
    property bool active: false
    pillHeight: Commons.Style.space(22)
    horizontalPadding: Commons.Style.space(10)
    uiFont: root.uiFont
    bold: active
    clickable: true
    textColor: active ? Commons.Color.accent : Commons.Color.foreground
    color: active
      ? Commons.Util.alpha(Commons.Color.accent, 0.22)
      : Commons.Util.alpha(Commons.Color.foreground, 0.08)
    border.width: 1
    border.color: active
      ? Commons.Color.accent
      : Commons.Util.alpha(Commons.Color.foreground, 0.14)
  }

  readonly property var presetOptions: [
    {
      id: "retro-pixel",
      label: "🕹️ Retro Pixel",
      summary: "32×32 · 6 core rows · 4–6 frames · 6–8 fps · Pixel"
    },
    {
      id: "smooth-arcade",
      label: "✨ Smooth Arcade",
      summary: "64×64 · 10 rows (extended) · 8–12 frames · 12–16 fps · Pixel"
    },
    {
      id: "hd-illustrated",
      label: "🎨 HD Illustrated",
      summary: "128×128 · 12 rows (waving/jumping) · 12–16 frames · 16–24 fps · Smooth"
    },
    {
      id: "custom",
      label: "⚙️ Custom",
      summary: "Configure art style, frame size, frame rate, and animation row set"
    }
  ]

  readonly property var artStyleOptions: [
    { id: "pixel-art", label: "Pixel Art" },
    { id: "16-bit-sprite", label: "16-Bit Sprite" },
    { id: "clean-vector", label: "Clean Vector" },
    { id: "hand-drawn", label: "Hand-Drawn" }
  ]

  readonly property var frameSizeOptions: [32, 64, 128]
  readonly property var fpsOptions: [4, 8, 16, 24]

  readonly property var rowSetOptions: [
    { id: "core-6", label: "6 Core Rows" },
    { id: "extended-10+", label: "10+ Extended Rows" }
  ]

  readonly property string activePresetSummary: {
    for (var i = 0; i < presetOptions.length; i++) {
      if (presetOptions[i].id === root.selectedPreset) {
        return presetOptions[i].summary
      }
    }
    return ""
  }

  function colorToHex(colorVal) {
    if (colorVal === undefined || colorVal === null) return ""
    var s = String(colorVal).trim()
    return /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(s) ? s : ""
  }

  function captureOmarchyThemePalette() {
    var palette = {}
    var bg = colorToHex(Commons.Color.background)
    var fg = colorToHex(Commons.Color.foreground)
    var muted = colorToHex(Commons.Color.muted)
    var accent = colorToHex(Commons.Color.accent)
    var urgent = colorToHex(Commons.Color.urgent)
    if (bg) palette.background = bg
    if (fg) palette.foreground = fg
    if (muted) palette.muted = muted
    if (accent) palette.accent = accent
    if (urgent) palette.urgent = urgent
    return palette
  }

  function buildPayload() {
    var payload = {
      prompt: String(promptInput.text || "").trim(),
      displayName: String(nameInput.text || "").trim(),
      preset: root.selectedPreset,
      seedFromOmarchyTheme: root.seedFromOmarchyTheme
    }
    if (root.selectedPreset === "custom") {
      payload.artStyle = root.customArtStyle
      payload.frameWidth = root.customFrameSize
      payload.frameHeight = root.customFrameSize
      payload.fps = root.customFps
      payload.rowSet = root.customRowSet
    }
    if (root.seedFromOmarchyTheme) {
      payload.themePalette = captureOmarchyThemePalette()
    }
    return payload
  }

  function submitBuilder() {
    if (root.submitting) return
    var trimmedPrompt = String(promptInput.text || "").trim()
    if (trimmedPrompt === "") {
      root.errorMessage = "Describe your Tomigarchy character before generating."
      return
    }
    root.errorMessage = ""
    root.submitting = true
    var payload = root.buildPayload()
    root.generateRequested(payload, function(ok, errMsg) {
      root.submitting = false
      if (ok) {
        promptInput.clear()
        nameInput.clear()
        root.errorMessage = ""
        root.expanded = false
      } else {
        root.errorMessage = errMsg && String(errMsg).trim() !== ""
          ? String(errMsg)
          : "Could not start Tomigarchy Builder session."
      }
    })
  }

  objectName: "avatarBuilderCard"
  implicitHeight: builderCol.implicitHeight + Commons.Style.space(16)
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
  color: root.expanded
    ? Commons.Util.alpha(Commons.Color.accent, 0.07)
    : Commons.Util.alpha(Commons.Color.foreground, 0.04)
  border.width: 1
  border.color: root.expanded
    ? Commons.Util.alpha(Commons.Color.accent, 0.45)
    : Commons.Util.alpha(Commons.Color.foreground, 0.12)

  Column {
    id: builderCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Commons.Style.space(8)
    spacing: Commons.Style.space(8)

    // Header Row with + Generate New Tomigarchy Toggle
    Row {
      id: headerRow
      width: parent.width
      spacing: Commons.Style.space(8)

      Column {
        width: Math.max(0, headerRow.width - toggleBtn.width - headerRow.spacing)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Commons.Style.space(2)

        Text {
          width: parent.width
          text: "TOMIGARCHY BUILDER"
          color: Commons.Color.accent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          elide: Text.ElideRight
        }

        Text {
          width: parent.width
          text: "Describe a custom character and watch your agent build & refine its sprite sheet."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      CompanionAvatarPill {
        id: toggleBtn
        anchors.verticalCenter: parent.verticalCenter
        pillHeight: Commons.Style.space(26)
        horizontalPadding: Commons.Style.space(14)
        text: root.expanded ? "Hide" : "+ Generate New Tomigarchy"
        uiFont: root.uiFont
        bold: true
        clickable: true
        clickAreaObjectName: "avatarBuilderToggleMouseArea"
        textColor: root.expanded ? Commons.Color.muted : Commons.Color.accent
        color: root.expanded
          ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
          : Commons.Util.alpha(Commons.Color.accent, 0.2)
        border.width: 1
        border.color: root.expanded
          ? Commons.Util.alpha(Commons.Color.foreground, 0.16)
          : Commons.Color.accent
        onClicked: {
          root.expanded = !root.expanded
          if (root.expanded) {
            promptInput.focusInput()
          }
        }
      }
    }

    // Collapsible Builder Form
    Column {
      id: formCol
      objectName: "avatarBuilderForm"
      visible: root.expanded
      width: parent.width
      spacing: Commons.Style.space(8)

      // Character Description Prompt
      Column {
        width: parent.width
        spacing: Commons.Style.space(4)

        Text {
          text: "Character description"
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        CompanionTextInput {
          id: promptInput
          objectName: "avatarBuilderPromptInput"
          width: parent.width
          placeholder: "e.g. Cozy cyberpunk red panda with glowing visor and tiny backpack"
          uiFont: root.uiFont
          highlightOnFocus: true
          onTextEdited: {
            if (root.errorMessage !== "") root.errorMessage = ""
          }
          onSubmitted: root.submitBuilder()
        }
      }

      // Optional Display Name
      Column {
        width: parent.width
        spacing: Commons.Style.space(4)

        Text {
          text: "Display name (optional)"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        CompanionTextInput {
          id: nameInput
          objectName: "avatarBuilderNameInput"
          width: parent.width
          placeholder: "e.g. Cyber Panda"
          uiFont: root.uiFont
          highlightOnFocus: true
          onSubmitted: root.submitBuilder()
        }
      }

      // Style & Smoothness Presets
      Column {
        width: parent.width
        spacing: Commons.Style.space(4)

        Text {
          text: "Style & smoothness preset"
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Flow {
          width: parent.width
          spacing: Commons.Style.space(4)

          Repeater {
            model: root.presetOptions

            OptionChip {
              required property var modelData
              pillHeight: Commons.Style.space(24)
              horizontalPadding: Commons.Style.space(12)
              active: root.selectedPreset === modelData.id
              text: modelData.label
              clickAreaObjectName: "avatarPreset_" + modelData.id
              onClicked: root.selectedPreset = modelData.id
            }
          }
        }

        Text {
          width: parent.width
          text: root.activePresetSummary
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // Expandable Custom Controls
      Rectangle {
        id: customBox
        objectName: "avatarBuilderCustomControls"
        visible: root.selectedPreset === "custom"
        width: parent.width
        implicitHeight: visible ? (customCol.implicitHeight + Commons.Style.space(14)) : 0
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.background, 0.45)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

        Column {
          id: customCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Commons.Style.space(7)
          spacing: Commons.Style.space(6)

          Text {
            text: "Art Style"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Flow {
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.artStyleOptions

              OptionChip {
                required property var modelData
                active: root.customArtStyle === modelData.id
                text: modelData.label
                clickAreaObjectName: "avatarArtStyle_" + modelData.id
                onClicked: root.customArtStyle = modelData.id
              }
            }
          }

          Text {
            text: "Frame Size"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Flow {
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.frameSizeOptions

              OptionChip {
                required property int modelData
                active: root.customFrameSize === modelData
                text: modelData + "×" + modelData
                clickAreaObjectName: "avatarFrameSize_" + modelData
                onClicked: root.customFrameSize = modelData
              }
            }
          }

          Text {
            text: "Frame Rate"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Flow {
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.fpsOptions

              OptionChip {
                required property int modelData
                active: root.customFps === modelData
                text: modelData + " fps"
                clickAreaObjectName: "avatarFps_" + modelData
                onClicked: root.customFps = modelData
              }
            }
          }

          Text {
            text: "Animation Row Set"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Flow {
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.rowSetOptions

              OptionChip {
                required property var modelData
                active: root.customRowSet === modelData.id
                text: modelData.label
                clickAreaObjectName: "avatarRowSet_" + modelData.id
                onClicked: root.customRowSet = modelData.id
              }
            }
          }
        }
      }

      // Seed from Current Omarchy Theme Palette Toggle
      Rectangle {
        id: themePaletteToggleCard
        width: parent.width
        implicitHeight: themeToggleRow.implicitHeight + Commons.Style.space(12)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
        activeFocusOnTab: true
        color: themePaletteToggleMouse.pressed
          ? Commons.Util.alpha(root.seedFromOmarchyTheme ? Commons.Color.accent : Commons.Color.foreground, 0.22)
          : (themePaletteToggleMouse.containsMouse
            ? (root.seedFromOmarchyTheme
              ? Commons.Util.alpha(Commons.Color.accent, 0.2)
              : Commons.Util.alpha(Commons.Color.foreground, 0.1))
            : (root.seedFromOmarchyTheme
              ? Commons.Util.alpha(Commons.Color.accent, 0.14)
              : Commons.Util.alpha(Commons.Color.foreground, 0.05)))
        border.width: themePaletteToggleCard.activeFocus ? 2 : 1
        border.color: themePaletteToggleCard.activeFocus
          ? Commons.Color.accent
          : (themePaletteToggleMouse.containsMouse
            ? (root.seedFromOmarchyTheme ? Commons.Color.accent : Commons.Util.alpha(Commons.Color.foreground, 0.26))
            : (root.seedFromOmarchyTheme
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.12)))

        Behavior on color {
          ColorAnimation { duration: 100 }
        }
        Behavior on border.color {
          ColorAnimation { duration: 100 }
        }

        Keys.onReturnPressed: function(event) { root.seedFromOmarchyTheme = !root.seedFromOmarchyTheme; event.accepted = true }
        Keys.onEnterPressed: function(event) { root.seedFromOmarchyTheme = !root.seedFromOmarchyTheme; event.accepted = true }
        Keys.onSpacePressed: function(event) { root.seedFromOmarchyTheme = !root.seedFromOmarchyTheme; event.accepted = true }

        Row {
          id: themeToggleRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          spacing: Commons.Style.space(8)

          Rectangle {
            id: checkBox
            anchors.verticalCenter: parent.verticalCenter
            width: Commons.Style.space(16)
            height: Commons.Style.space(16)
            radius: Commons.Style.space(3)
            color: root.seedFromOmarchyTheme
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.background, 0.6)
            border.width: 1
            border.color: root.seedFromOmarchyTheme
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.25)

            Text {
              anchors.centerIn: parent
              visible: root.seedFromOmarchyTheme
              text: "✓"
              color: Commons.Color.background
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }
          }

          Column {
            width: Math.max(0, themeToggleRow.width - checkBox.width - swatchRow.width - (themeToggleRow.spacing * 2))
            anchors.verticalCenter: parent.verticalCenter
            spacing: Commons.Style.space(1)

            Text {
              width: parent.width
              text: "Seed from Current Omarchy Theme"
              color: root.seedFromOmarchyTheme ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }

            Text {
              width: parent.width
              text: root.seedFromOmarchyTheme
                ? "Using active desktop palette tokens"
                : "Off · distinct character palette"
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
            }
          }

          Row {
            id: swatchRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Commons.Style.space(3)

            Rectangle {
              width: Commons.Style.space(10)
              height: Commons.Style.space(10)
              radius: width / 2
              color: Commons.Color.accent
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)
            }
            Rectangle {
              width: Commons.Style.space(10)
              height: Commons.Style.space(10)
              radius: width / 2
              color: Commons.Color.foreground
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.background, 0.3)
            }
            Rectangle {
              width: Commons.Style.space(10)
              height: Commons.Style.space(10)
              radius: width / 2
              color: Commons.Color.urgent
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)
            }
          }
        }

        MouseArea {
          id: themePaletteToggleMouse
          objectName: "avatarThemePaletteToggleMouseArea"
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.seedFromOmarchyTheme = !root.seedFromOmarchyTheme
        }
      }

      // Error message
      Text {
        objectName: "avatarBuilderErrorText"
        visible: root.errorMessage !== ""
        width: parent.width
        text: root.errorMessage
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        wrapMode: Text.WordWrap
      }

      // Submit Row
      Row {
        width: parent.width
        spacing: Commons.Style.space(6)
        layoutDirection: Qt.RightToLeft

        CompanionAvatarPill {
          pillHeight: Commons.Style.space(28)
          horizontalPadding: Commons.Style.space(16)
          text: root.submitting ? "Launching Builder..." : "Generate Tomigarchy"
          uiFont: root.uiFont
          bold: true
          clickable: !root.submitting
          clickAreaObjectName: "avatarBuilderSubmitMouseArea"
          textColor: Commons.Color.accent
          color: Commons.Util.alpha(Commons.Color.accent, root.submitting ? 0.12 : 0.24)
          border.width: 1
          border.color: Commons.Color.accent
          onClicked: root.submitBuilder()
        }
      }
    }
  }
}
