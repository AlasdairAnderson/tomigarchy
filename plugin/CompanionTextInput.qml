import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property alias text: input.text
  readonly property alias inputActiveFocus: input.activeFocus
  readonly property bool inputFocused: input.activeFocus || input.focus
  property string externalText: ""
  property bool syncExternalText: false
  property string placeholder: ""
  property bool showPlaceholder: true
  property string uiFont: Commons.Style.font.family
  property real backgroundAlpha: 0.6
  property bool highlightOnFocus: false
  property bool secret: false

  property string _lastSubmittedText: ""
  property bool _hasSubmittedText: false

  signal submitted(string value)
  signal textEdited()
  signal escapePressed()

  function clear() {
    input.text = ""
  }

  function focusInput() {
    input.focus = true
    input.forceActiveFocus()
  }

  function triggerSubmit() {
    root._lastSubmittedText = input.text
    root._hasSubmittedText = true
    root.submitted(input.text)
  }

  height: Commons.Style.space(26)
  radius: Commons.Style.space(4)
  color: Commons.Util.alpha(Commons.Color.background, root.backgroundAlpha)
  border.width: 1
  border.color: (root.highlightOnFocus && input.activeFocus)
    ? Commons.Color.accent
    : Commons.Util.alpha(Commons.Color.foreground, root.highlightOnFocus ? 0.2 : 0.18)

  Component.onCompleted: {
    if (root.syncExternalText) {
      input.text = root.externalText
    }
  }

  onExternalTextChanged: {
    if (root.syncExternalText && !input.activeFocus) {
      input.text = root.externalText
    }
  }

  TextInput {
    id: input
    anchors.fill: parent
    anchors.margins: Commons.Style.space(4)
    verticalAlignment: TextInput.AlignVCenter
    color: Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    echoMode: root.secret ? TextInput.Password : TextInput.Normal
    clip: true
    focus: false

    Text {
      text: root.placeholder
      color: Commons.Color.muted
      visible: root.showPlaceholder && root.placeholder !== "" && !input.text && !input.activeFocus
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      anchors.verticalCenter: parent.verticalCenter
      elide: Text.ElideRight
      width: parent.width
    }

    onTextEdited: {
      root._hasSubmittedText = false
      root.textEdited()
    }

    onAccepted: {
      root.triggerSubmit()
    }
    Keys.onEscapePressed: function(event) {
      root.escapePressed()
      event.accepted = true
    }
    onEditingFinished: {
      if (root.syncExternalText && input.text !== root.externalText
          && (!root._hasSubmittedText || input.text !== root._lastSubmittedText)) {
        root.triggerSubmit()
      }
    }
  }
}
