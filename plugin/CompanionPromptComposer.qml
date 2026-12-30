import QtQuick
import qs.Commons as Commons
import "SessionState.js" as SessionState

Column {
  id: root

  property var controller: null
  property var subject: null
  property bool showPlaceholder: false
  property string uiFont: Commons.Style.font.family

  readonly property string subjectId: root.subject && root.subject.id ? String(root.subject.id) : ""
  readonly property bool isRunning: Boolean(root.subject && root.subject.execution === "running")
  readonly property var pendingMap: root.controller && root.controller.pendingActions ? root.controller.pendingActions : ({})
  readonly property var promptPending: SessionState.findPendingAction(root.pendingMap, root.subjectId, "prompt")
  readonly property var inlineErrorsMap: root.controller && root.controller.inlineErrors ? root.controller.inlineErrors : ({})
  readonly property string inlineErrorText: SessionState.findInlineError(root.inlineErrorsMap, root.subjectId, "prompt")

  visible: !!(root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("prompt") !== -1)
  spacing: Commons.Style.space(4)

  Text {
    objectName: "promptComposerInlineError"
    visible: root.inlineErrorText !== ""
    width: parent.width
    text: root.inlineErrorText
    color: Commons.Color.urgent
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    wrapMode: Text.WordWrap
  }

  Row {
    width: parent.width
    spacing: Commons.Style.space(6)

    CompanionTextInput {
      id: promptInput
      width: parent.width - sendBtn.width - Commons.Style.space(6)
      enabled: root.promptPending === null
      opacity: root.promptPending === null ? 1.0 : 0.65
      uiFont: root.uiFont
      backgroundAlpha: 0.5
      showPlaceholder: root.showPlaceholder
      highlightOnFocus: true
      placeholder: root.isRunning ? "Steer active turn..." : "Send a message..."
      onTextEdited: {
        if (root.subjectId && root.controller && typeof root.controller.clearInlineError === "function") {
          root.controller.clearInlineError(root.subjectId, "prompt")
        }
      }
      onSubmitted: function(value) {
        if (root.promptPending !== null) return
        var trimmed = String(value || "").trim()
        if (trimmed !== "" && root.subject && root.controller && typeof root.controller.promptSubject === "function") {
          sendBtn.flashPressed()
          root.controller.promptSubject(root.subject.id, trimmed, root.isRunning ? "steer" : undefined, function(ok) {
            if (ok) {
              promptInput.clear()
            }
          })
        }
      }
    }

    CompanionButton {
      id: sendBtn
      text: root.isRunning ? "Steer" : "Send"
      busy: root.promptPending !== null
      busyText: root.promptPending && root.promptPending.label
        ? root.promptPending.label
        : (root.isRunning ? "Steering..." : "Sending...")
      variant: "subtle"
      active: true
      compact: true
      buttonHeight: Commons.Style.space(26)
      horizontalPadding: Commons.Style.space(12)
      buttonRadius: Commons.Style.space(4)
      uiFont: root.uiFont
      onClicked: promptInput.triggerSubmit()
    }
  }
}
