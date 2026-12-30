import QtQuick
import qs.Commons as Commons
import "SessionState.js" as SessionState

Column {
  id: root

  property var controller: null
  property var subject: null
  property string uiFont: Commons.Style.font.family

  readonly property string subjectId: root.subject && root.subject.id ? String(root.subject.id) : ""
  readonly property var pendingMap: root.controller && root.controller.pendingActions ? root.controller.pendingActions : ({})
  readonly property var inlineErrorsMap: root.controller && root.controller.inlineErrors ? root.controller.inlineErrors : ({})
  readonly property var resumePending: SessionState.findPendingAction(root.pendingMap, root.subjectId, "resume")
  readonly property string resumeErrorText: SessionState.findInlineError(root.inlineErrorsMap, root.subjectId, "resume")

  spacing: Commons.Style.space(4)

  Row {
    id: actionsRow
    spacing: Commons.Style.space(6)

    CompanionButton {
      id: resumeBtn
      objectName: "subjectActionResumeBtn"
      visible: !!(root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("resume") !== -1)
      text: "Restore"
      busy: root.resumePending !== null
      busyText: root.resumePending && root.resumePending.label ? root.resumePending.label : "Restoring..."
      variant: "subtle"
      active: true
      compact: true
      buttonHeight: Commons.Style.space(24)
      horizontalPadding: Commons.Style.space(14)
      buttonRadius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
      uiFont: root.uiFont
      onClicked: {
        if (root.subject && root.controller && typeof root.controller.resumeSubject === "function") {
          root.controller.resumeSubject(root.subject.id)
        }
      }
    }
  }

  Text {
    objectName: "subjectActionResumeError"
    visible: root.resumeErrorText !== ""
    text: root.resumeErrorText
    color: Commons.Color.urgent
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    wrapMode: Text.WordWrap
    width: Math.max(actionsRow.implicitWidth, Commons.Style.space(160))
  }
}
