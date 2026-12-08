import QtQuick
import qs.Commons as Commons

CompanionInteractiveSurface {
  id: root

  property string text: ""
  property string busyText: ""
  // Variants: "subtle" | "accent" | "urgent" | "ghost"
  property string variant: "subtle"
  property bool active: false
  property bool compact: false
  property bool scaleOnPress: root.compact
  property int horizontalPadding: Commons.Style.space(12)
  property int buttonHeight: Commons.Style.space(24)
  property int buttonRadius: Commons.Style.space(4)
  property string uiFont: Commons.Style.font.family
  property int fontPixelSize: Commons.Style.font.caption
  property bool bold: true
  property int elideMode: Text.ElideNone
  property int trailingReserve: 0

  readonly property string displayText: (root.busy && root.busyText !== "") ? root.busyText : root.text
  readonly property alias labelItem: labelText

  readonly property var variantPalette: {
    if (root.variant === "accent") {
      return {
        restBg: Commons.Color.accent,
        hoverBg: Commons.Util.alpha(Commons.Color.accent, 0.88),
        pressedBg: Commons.Util.alpha(Commons.Color.accent, 0.72),
        restBorder: Commons.Color.accent,
        hoverBorder: Commons.Color.accent,
        fg: Commons.Color.background,
        focusBorder: Commons.Color.foreground
      }
    }
    if (root.variant === "urgent") {
      return {
        restBg: Commons.Util.alpha(Commons.Color.urgent, 0.2),
        hoverBg: Commons.Util.alpha(Commons.Color.urgent, 0.3),
        pressedBg: Commons.Util.alpha(Commons.Color.urgent, 0.4),
        restBorder: Commons.Color.urgent,
        hoverBorder: Commons.Color.urgent,
        fg: Commons.Color.urgent,
        focusBorder: Commons.Color.accent
      }
    }
    if (root.variant === "ghost") {
      return {
        restBg: Commons.Util.alpha(Commons.Color.foreground, 0.0),
        hoverBg: Commons.Util.alpha(Commons.Color.foreground, 0.12),
        pressedBg: Commons.Util.alpha(Commons.Color.foreground, 0.2),
        restBorder: Commons.Util.alpha(Commons.Color.foreground, 0.0),
        hoverBorder: Commons.Util.alpha(Commons.Color.foreground, 0.14),
        fg: Commons.Color.foreground,
        focusBorder: Commons.Color.accent
      }
    }
    if (root.active) {
      return {
        restBg: Commons.Util.alpha(Commons.Color.accent, 0.22),
        hoverBg: Commons.Util.alpha(Commons.Color.accent, 0.3),
        pressedBg: Commons.Util.alpha(Commons.Color.accent, 0.38),
        restBorder: Commons.Color.accent,
        hoverBorder: Commons.Color.accent,
        fg: Commons.Color.accent,
        focusBorder: Commons.Color.accent
      }
    }
    return {
      restBg: Commons.Util.alpha(Commons.Color.foreground, 0.08),
      hoverBg: Commons.Util.alpha(Commons.Color.foreground, 0.15),
      pressedBg: Commons.Util.alpha(Commons.Color.foreground, 0.22),
      restBorder: Commons.Util.alpha(Commons.Color.foreground, 0.16),
      hoverBorder: Commons.Util.alpha(Commons.Color.foreground, 0.3),
      fg: Commons.Color.foreground,
      focusBorder: Commons.Color.accent
    }
  }

  implicitHeight: root.buttonHeight
  implicitWidth: labelText.implicitWidth + root.horizontalPadding
  height: root.buttonHeight
  width: implicitWidth
  radius: root.buttonRadius
  scale: (root.scaleOnPress && root.pressed) ? 0.97 : 1.0

  color: root.pressed
    ? root.variantPalette.pressedBg
    : (root.hovered ? root.variantPalette.hoverBg : root.variantPalette.restBg)
  border.width: root.showFocusRing ? 2 : 1
  border.color: root.showFocusRing
    ? root.variantPalette.focusBorder
    : (root.hovered || root.pressed ? root.variantPalette.hoverBorder : root.variantPalette.restBorder)

  Behavior on scale {
    NumberAnimation { duration: 70; easing.type: Easing.OutQuad }
  }

  Text {
    id: labelText
    anchors.centerIn: parent
    anchors.horizontalCenterOffset: -Math.round(root.trailingReserve / 2)
    width: root.elideMode !== Text.ElideNone
      ? Math.min(implicitWidth, Math.max(0, root.width - Commons.Style.space(8) - root.trailingReserve))
      : implicitWidth
    text: root.displayText
    color: root.variantPalette.fg
    font.family: root.uiFont
    font.pixelSize: root.fontPixelSize
    font.bold: root.bold
    elide: root.elideMode
    maximumLineCount: 1
    horizontalAlignment: Text.AlignHCenter
  }
}
