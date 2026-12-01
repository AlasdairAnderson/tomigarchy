import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Column {
  id: root

  property var controller: null
  property string subjectId: ""
  property var attentionList: []
  property string uiFont: Commons.Style.font.family

  readonly property var liveAttentionList: Helpers.filterLiveAttention(root.attentionList)

  visible: root.liveAttentionList.length > 0
  spacing: Commons.Style.space(6)

  Repeater {
    model: root.liveAttentionList

    Rectangle {
      id: attnCard
      required property var modelData

      function submitAnswer(value) {
        if (!root.subjectId || !root.controller || typeof root.controller.answerSubject !== "function") return
        root.controller.answerSubject(
          root.subjectId,
          attnCard.modelData.requestId,
          attnCard.modelData.turnId || "",
          value,
          attnCard.modelData.questionId || ""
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
            text: Helpers.attentionKindMeta(attnCard.modelData.kind).liveTitle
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
              onClicked: Helpers.dispatchAttentionChoice(
                root.controller,
                root.subjectId,
                attnCard.modelData,
                choiceBtn.modelData,
                ""
              )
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
            uiFont: root.uiFont
            onSubmitted: function(value) {
              var trimmed = String(value || "").trim()
              if (trimmed !== "") {
                attnCard.submitAnswer(trimmed)
                answerInput.clear()
              }
            }
          }

          Rectangle {
            id: submitBtn
            height: Commons.Style.space(26)
            width: submitText.implicitWidth + Commons.Style.space(12)
            radius: Commons.Style.space(4)
            color: Commons.Color.accent

            Text {
              id: submitText
              anchors.centerIn: parent
              text: "Submit"
              color: Commons.Color.background
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: answerInput.triggerSubmit()
            }
          }
        }
      }
    }
  }
}
