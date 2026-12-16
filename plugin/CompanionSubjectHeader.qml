import QtQuick
import qs.Commons as Commons
import "SessionPresentation.js" as SessionPresentation

Column {
  id: root

  property var subject: null
  property var workspaceContext: ({ entries: [], scratchDir: "" })
  property var providersList: []
  property string uiFont: Commons.Style.font.family

  readonly property var workspaceInfo: SessionPresentation.resolveSessionWorkspace(
    root.subject,
    root.workspaceContext
  )
  readonly property string subtitleText: SessionPresentation.formatSessionSubtitle(
    root.subject,
    root.workspaceInfo,
    { detail: true }
  )
  readonly property var statusInfo: SessionPresentation.resolveSessionStatus(root.subject, root.providersList)
  readonly property color statusColor: SessionPresentation.resolveStatusColor(root.statusInfo.tone, Commons.Color)

  spacing: Commons.Style.space(4)

  Text {
    objectName: "detailSessionTitle"
    text: root.subject ? (root.subject.title || root.subject.id) : ""
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.body
    font.bold: true
    elide: Text.ElideRight
    maximumLineCount: 1
    width: parent.width
  }

  Row {
    id: detailMetaRow
    width: parent.width
    spacing: Commons.Style.space(6)

    WorkspaceIcon {
      id: detailWorkspaceIcon
      objectName: "detailWorkspaceIcon"
      anchors.verticalCenter: parent.verticalCenter
      width: Commons.Style.space(16)
      height: width
      entry: root.workspaceInfo.iconEntry
      Accessible.role: Accessible.Graphic
      Accessible.name: root.workspaceInfo.accessibleName
    }

    Text {
      id: detailSubtitleText
      objectName: "detailSessionSubtitle"
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(
        Commons.Style.space(40),
        detailMetaRow.width
          - detailWorkspaceIcon.width
          - detailStatusRow.width
          - (detailMetaRow.spacing * 2)
      )
      text: root.subtitleText
      textFormat: Text.PlainText
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      elide: Text.ElideRight
      maximumLineCount: 1
    }

    Row {
      id: detailStatusRow
      objectName: "detailStatusIndicator"
      anchors.verticalCenter: parent.verticalCenter
      spacing: Commons.Style.space(4)
      Accessible.role: Accessible.StaticText
      Accessible.name: root.statusInfo.label

      Text {
        objectName: "detailStatusIcon"
        anchors.verticalCenter: parent.verticalCenter
        text: root.statusInfo.glyph
        textFormat: Text.PlainText
        color: root.statusColor
        font.family: Commons.Style.font.family
        font.pixelSize: Commons.Style.space(12)
        Accessible.role: Accessible.StaticText
        Accessible.name: root.statusInfo.label
      }

      Text {
        objectName: "detailStatusLabel"
        anchors.verticalCenter: parent.verticalCenter
        text: root.statusInfo.label
        textFormat: Text.PlainText
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }
    }
  }
}
