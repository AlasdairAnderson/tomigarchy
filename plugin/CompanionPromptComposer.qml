import QtQuick
import qs.Commons as Commons

Row {
  id: root

  property var controller: null
  property var subject: null
  property bool showPlaceholder: false
  property string uiFont: Commons.Style.font.family

  visible: !!(root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("prompt") !== -1)
  spacing: Commons.Style.space(6)

  Rectangle {
    width: parent.width - sendBtn.width - Commons.Style.space(6)
    height: Commons.Style.space(26)
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.background, 0.5)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

    TextInput {
      id: promptInput
      anchors.fill: parent
      anchors.margins: Commons.Style.space(4)
      verticalAlignment: TextInput.AlignVCenter
      color: Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      clip: true

      Text {
        text: root.subject && root.subject.execution === "running" ? "Steer active turn..." : "Send a message..."
        color: Commons.Color.muted
        visible: root.showPlaceholder && !promptInput.text && !promptInput.activeFocus
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }

      function triggerPrompt() {
        if (promptInput.text.trim() !== "" && root.subject && root.controller && typeof root.controller.promptSubject === "function") {
          root.controller.promptSubject(root.subject.id, promptInput.text.trim())
          promptInput.text = ""
        }
      }

      onAccepted: triggerPrompt()
    }
  }

  Rectangle {
    id: sendBtn
    height: Commons.Style.space(26)
    width: sendText.implicitWidth + Commons.Style.space(12)
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.accent, 0.25)
    border.width: 1
    border.color: Commons.Color.accent

    Text {
      id: sendText
      anchors.centerIn: parent
      text: root.subject && root.subject.execution === "running" ? "Steer" : "Send"
      color: Commons.Color.accent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: promptInput.triggerPrompt()
    }
  }
}
