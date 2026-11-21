import QtQuick
import qs.Commons as Commons

Row {
  id: root

  property var controller: null
  property var subject: null
  property string uiFont: Commons.Style.font.family

  spacing: Commons.Style.space(6)

  Rectangle {
    id: resumeBtn
    visible: !!(root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("resume") !== -1)
    height: Commons.Style.space(24)
    width: resumeText.implicitWidth + Commons.Style.space(14)
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.accent, 0.2)
    border.width: 1
    border.color: Commons.Color.accent

    Text {
      id: resumeText
      anchors.centerIn: parent
      text: "Resume"
      color: Commons.Color.accent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (root.subject && root.controller && typeof root.controller.resumeSubject === "function") {
          root.controller.resumeSubject(root.subject.id)
        }
      }
    }
  }

  Rectangle {
    id: ackBtn
    visible: !!(root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.unread === true)
    height: Commons.Style.space(24)
    width: ackText.implicitWidth + Commons.Style.space(14)
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
    color: Commons.Color.accent

    Text {
      id: ackText
      anchors.centerIn: parent
      text: "Acknowledge"
      color: Commons.Color.background
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (root.subject && root.controller && typeof root.controller.acknowledgeSubject === "function") {
          root.controller.acknowledgeSubject(root.subject.id)
        }
      }
    }
  }
}
