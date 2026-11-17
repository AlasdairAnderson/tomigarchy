import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as Loader

Column {
  id: root

  property var controller: null
  property string subjectId: ""
  property var attentionList: []
  property string uiFont: Commons.Style.font.family

  readonly property var liveAttentionList: Loader.filterLiveAttention(root.attentionList)

  visible: root.liveAttentionList.length > 0
  spacing: Commons.Style.space(6)

  Repeater {
    model: root.liveAttentionList

    Rectangle {
      id: attnCard
      required property var modelData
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
            text: attnCard.modelData.kind === "answer" ? "QUESTION" : "APPROVAL REQUIRED"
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

        // Choices Buttons
        Flow {
          visible: !!(attnCard.modelData.choices !== undefined && attnCard.modelData.choices.length > 0)
          width: parent.width
          spacing: Commons.Style.space(6)

          Repeater {
            model: attnCard.modelData.choices || []

            Rectangle {
              id: choiceBtn
              required property var modelData
              height: Commons.Style.space(24)
              width: choiceText.implicitWidth + Commons.Style.space(16)
              radius: Commons.Style.space(4)
              color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                ? Commons.Util.alpha(Commons.Color.urgent, 0.25)
                : (choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                  ? Commons.Color.accent
                  : Commons.Util.alpha(Commons.Color.foreground, 0.15))
              border.width: 1
              border.color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                ? Commons.Color.urgent
                : (choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                  ? Commons.Color.accent
                  : Commons.Util.alpha(Commons.Color.foreground, 0.15))

              Text {
                id: choiceText
                anchors.centerIn: parent
                text: choiceBtn.modelData ? choiceBtn.modelData.label : ""
                color: choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                  ? Commons.Color.background
                  : (choiceBtn.modelData && choiceBtn.modelData.style === "urgent" ? Commons.Color.urgent : Commons.Color.foreground)
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (!root.subjectId || !root.controller) return
                  if (attnCard.modelData.kind === "answer") {
                    if (typeof root.controller.answerSubject === "function") {
                      root.controller.answerSubject(
                        root.subjectId,
                        attnCard.modelData.requestId,
                        attnCard.modelData.turnId || "",
                        choiceBtn.modelData.id,
                        attnCard.modelData.questionId || ""
                      )
                    }
                  } else if (typeof root.controller.approveSubject === "function") {
                    root.controller.approveSubject(
                      root.subjectId,
                      attnCard.modelData.requestId,
                      attnCard.modelData.turnId || "",
                      choiceBtn.modelData.id
                    )
                  }
                }
              }
            }
          }
        }

        // Freeform Text Input
        Row {
          visible: attnCard.modelData.kind === "answer" && (!attnCard.modelData.choices || attnCard.modelData.choices.length === 0)
          width: parent.width
          spacing: Commons.Style.space(6)

          Rectangle {
            width: parent.width - submitBtn.width - Commons.Style.space(6)
            height: Commons.Style.space(26)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.background, 0.6)
            border.width: 1
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)

            TextInput {
              id: answerInput
              anchors.fill: parent
              anchors.margins: Commons.Style.space(4)
              verticalAlignment: TextInput.AlignVCenter
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              clip: true
              focus: false

              function triggerAnswer() {
                if (answerInput.text.trim() !== "" && root.subjectId && root.controller && typeof root.controller.answerSubject === "function") {
                  root.controller.answerSubject(
                    root.subjectId,
                    attnCard.modelData.requestId,
                    attnCard.modelData.turnId || "",
                    answerInput.text.trim(),
                    attnCard.modelData.questionId || ""
                  )
                  answerInput.text = ""
                }
              }

              onAccepted: triggerAnswer()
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
              onClicked: answerInput.triggerAnswer()
            }
          }
        }
      }
    }
  }
}
