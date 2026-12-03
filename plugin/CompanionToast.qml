import QtQuick
import qs.Commons as Commons

Rectangle {
  id: toastRoot

  property var toastData: null
  property string uiFont: Commons.Style.font.family
  property real maxWidth: Commons.Style.space(320)
  property string mouseAreaObjectName: "companionToastMouseArea"

  signal dismissRequested()

  readonly property bool hasToast: Boolean(toastRoot.toastData && toastRoot.toastData.message && String(toastRoot.toastData.message).trim() !== "")
  readonly property string toastKind: toastRoot.toastData && toastRoot.toastData.kind ? String(toastRoot.toastData.kind) : "info"
  readonly property bool isError: toastRoot.toastKind === "error"
  readonly property string toastMessage: toastRoot.hasToast ? String(toastRoot.toastData.message) : ""
  readonly property color toneColor: toastRoot.isError ? Commons.Color.urgent : Commons.Color.accent

  visible: opacity > 0.01
  opacity: toastRoot.hasToast ? 1.0 : 0.0
  implicitHeight: toastRow.implicitHeight + Commons.Style.space(10)
  implicitWidth: Math.min(toastRoot.maxWidth, toastRow.implicitWidth + Commons.Style.space(18))
  height: implicitHeight
  width: implicitWidth
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(12)
  color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
  border.width: 1
  border.color: toastMouse.containsMouse
    ? toastRoot.toneColor
    : Commons.Util.alpha(toastRoot.toneColor, toastRoot.isError ? 0.85 : 0.6)

  Behavior on opacity {
    NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
  }

  Behavior on border.color {
    ColorAnimation { duration: 100 }
  }

  // Subtle semantic tint overlay inside the pill
  Rectangle {
    anchors.fill: parent
    radius: parent.radius
    color: Commons.Util.alpha(toastRoot.toneColor, toastRoot.isError ? 0.14 : 0.08)
  }

  Row {
    id: toastRow
    anchors.centerIn: parent
    spacing: Commons.Style.space(6)

    Text {
      id: toastGlyph
      anchors.verticalCenter: parent.verticalCenter
      text: toastRoot.isError ? "!" : "✓"
      color: toastRoot.toneColor
      font.family: toastRoot.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }

    Text {
      id: toastText
      objectName: "companionToastText"
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, Math.max(Commons.Style.space(60), toastRoot.maxWidth - toastGlyph.implicitWidth - Commons.Style.space(28)))
      text: toastRoot.toastMessage
      color: toastRoot.isError ? Commons.Color.urgent : Commons.Color.foreground
      font.family: toastRoot.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: toastRoot.isError
      elide: Text.ElideRight
      maximumLineCount: 2
      wrapMode: Text.WordWrap
    }
  }

  MouseArea {
    id: toastMouse
    objectName: toastRoot.mouseAreaObjectName
    anchors.fill: parent
    hoverEnabled: true
    enabled: toastRoot.hasToast
    cursorShape: toastRoot.hasToast ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: toastRoot.dismissRequested()
  }
}
