import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "SessionState.js" as SessionState

Column {
  id: root

  property var controller: null
  property string subjectId: ""
  property var attentionList: []
  property string uiFont: Commons.Style.font.family

  readonly property var liveAttentionList: SessionState.filterLiveAttention(root.attentionList)

  visible: root.liveAttentionList.length > 0
  spacing: Commons.Style.space(6)

  Repeater {
    model: root.liveAttentionList

    Rectangle {
      id: attnCard
      required property var modelData

      readonly property string reqId: attnCard.modelData && attnCard.modelData.requestId ? String(attnCard.modelData.requestId) : ""
      readonly property var pendingMap: root.controller && root.controller.pendingActions ? root.controller.pendingActions : ({})
      readonly property var pendingEntry: SessionState.findPendingAttentionAction(attnCard.pendingMap, root.subjectId, attnCard.reqId)
      readonly property bool isBusy: attnCard.pendingEntry !== null
      readonly property string busyLabel: attnCard.pendingEntry && attnCard.pendingEntry.label ? String(attnCard.pendingEntry.label) : ""
      readonly property var inlineErrorsMap: root.controller && root.controller.inlineErrors ? root.controller.inlineErrors : ({})
      readonly property string inlineErrorText: SessionState.findInlineError(attnCard.inlineErrorsMap, root.subjectId, attnCard.reqId ? ("attention:" + attnCard.reqId) : "")

      function submitAnswer(value, onResult) {
        if (attnCard.isBusy) return
        if (!root.subjectId || !root.controller || typeof root.controller.answerSubject !== "function") return
        root.controller.answerSubject(
          root.subjectId,
          attnCard.modelData.requestId,
          attnCard.modelData.turnId || "",
          value,
          attnCard.modelData.questionId || "",
          onResult
        )
      }

      width: parent.width
      implicitHeight: attnCardCol.implicitHeight + Commons.Style.space(12)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.urgent, 0.08)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.urgent, 0.3)

      Column {
        id: attnCardCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(6)

        Row {
          width: parent.width
          spacing: Commons.Style.space(6)

          Text {
            text: SessionState.attentionKindMeta(attnCard.modelData.kind).liveTitle
            color: Commons.Color.urgent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Text {
            visible: attnCard.modelData.operation !== undefined && attnCard.modelData.operation !== ""
            text: "• " + (attnCard.modelData.operation || "") + (attnCard.modelData.resource ? (" on " + attnCard.modelData.resource) : "")
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            elide: Text.ElideRight
            width: parent.width - Commons.Style.space(140)
          }
        }

        Text {
          visible: attnCard.modelData.prompt !== undefined && attnCard.modelData.prompt !== ""
          text: attnCard.modelData.prompt || ""
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.body
          wrapMode: Text.Wrap
          width: parent.width
        }

        CompanionRateLimitCountdown {
          objectName: "attentionRateLimitCountdown_" + (attnCard.modelData.requestId || "")
          width: parent.width
          rateLimitResetAt: attnCard.modelData.rateLimitResetAt || ""
          uiFont: root.uiFont
        }

        // Choices Buttons
        Flow {
          visible: !!(attnCard.modelData.choices !== undefined && attnCard.modelData.choices.length > 0)
          width: parent.width
          spacing: Commons.Style.space(6)

          Repeater {
            model: attnCard.modelData.choices || []

            CompanionChoiceButton {
              id: choiceBtn
              required property var modelData
              objectName: "attentionChoiceBtn_" + (choiceBtn.modelData ? choiceBtn.modelData.id : "")
              mouseAreaObjectName: "attentionChoiceMouse_" + (choiceBtn.modelData ? choiceBtn.modelData.id : "")
              choiceData: choiceBtn.modelData
              horizontalPadding: Commons.Style.space(16)
              uiFont: root.uiFont
              disabled: attnCard.isBusy
              busy: attnCard.isBusy && SessionState.isChoicePending(attnCard.pendingEntry, choiceBtn.modelData ? choiceBtn.modelData.id : "")
              busyText: attnCard.busyLabel
              onClicked: {
                if (attnCard.isBusy) return
                SessionState.dispatchAttentionChoice(
                  root.controller,
                  root.subjectId,
                  attnCard.modelData,
                  choiceBtn.modelData,
                  ""
                )
              }
            }
          }
        }

        // Freeform Text Input
        Row {
          visible: attnCard.modelData.kind === "answer" && (!attnCard.modelData.choices || attnCard.modelData.choices.length === 0)
          width: parent.width
          spacing: Commons.Style.space(6)

          CompanionTextInput {
            id: answerInput
            width: parent.width - submitBtn.width - Commons.Style.space(6)
            enabled: !attnCard.isBusy
            opacity: attnCard.isBusy ? 0.65 : 1.0
            uiFont: root.uiFont
            highlightOnFocus: true
            onTextEdited: {
              if (root.subjectId && attnCard.reqId && root.controller && typeof root.controller.clearInlineError === "function") {
                root.controller.clearInlineError(root.subjectId, "attention:" + attnCard.reqId)
              }
            }
            onSubmitted: function(value) {
              if (attnCard.isBusy) return
              var trimmed = String(value || "").trim()
              if (trimmed !== "") {
                submitBtn.flashPressed()
                attnCard.submitAnswer(trimmed, function(ok) {
                  if (ok) {
                    answerInput.clear()
                  }
                })
              }
            }
          }

          CompanionButton {
            id: submitBtn
            text: "Submit"
            busy: attnCard.isBusy
            busyText: attnCard.busyLabel !== "" ? attnCard.busyLabel : "Sending answer..."
            variant: "accent"
            compact: true
            buttonHeight: Commons.Style.space(26)
            horizontalPadding: Commons.Style.space(12)
            buttonRadius: Commons.Style.space(4)
            uiFont: root.uiFont
            onClicked: answerInput.triggerSubmit()
          }
        }

        // Inline busy status & error strip
        Text {
          objectName: "attentionBusyStatus_" + attnCard.reqId
          visible: attnCard.isBusy && attnCard.busyLabel !== ""
          width: parent.width
          text: attnCard.busyLabel
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        Text {
          objectName: "attentionInlineError_" + attnCard.reqId
          visible: attnCard.inlineErrorText !== ""
          width: parent.width
          text: attnCard.inlineErrorText
          color: Commons.Color.urgent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}
