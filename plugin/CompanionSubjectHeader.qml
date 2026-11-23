import QtQuick
import qs.Commons as Commons

Row {
  id: root

  property var controller: null
  property var subject: null
  property string uiFont: Commons.Style.font.family

  spacing: Commons.Style.space(8)

  Column {
    width: parent.width - actionButtons.width - (actionButtons.width > 0 ? Commons.Style.space(8) : 0)
    spacing: Commons.Style.space(2)

    Text {
      text: root.subject ? (root.subject.title || root.subject.id) : ""
      color: Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.body
      font.bold: true
      elide: Text.ElideRight
      width: parent.width
    }

    Text {
      visible: !!(root.subject && root.subject.workspaceLabel !== undefined && root.subject.workspaceLabel !== "")
      text: root.subject && root.subject.workspaceLabel ? root.subject.workspaceLabel : ""
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      elide: Text.ElideRight
      width: parent.width
    }
  }

  CompanionSubjectActions {
    id: actionButtons
    controller: root.controller
    subject: root.subject
    uiFont: root.uiFont
  }
}
