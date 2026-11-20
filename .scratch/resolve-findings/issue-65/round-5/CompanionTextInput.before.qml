import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property alias text: input.text
  property string externalText: ""
  property bool syncExternalText: false
  property string placeholder: ""
  property bool showPlaceholder: true
  property string uiFont: Commons.Style.font.family
  property real backgroundAlpha: 0.6
  property bool highlightOnFocus: false

  property bool _ignoreNextEditingFinished: false

  signal submitted(string value)

  function clear() {
    input.text = ""
  }

  function triggerSubmit() {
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

    onAccepted: {
      if (root.syncExternalText) {
        root._ignoreNextEditingFinished = true
      }
      root.triggerSubmit()
    }
    onEditingFinished: {
      if (root._ignoreNextEditingFinished) {
        root._ignoreNextEditingFinished = false
        return
      }
      if (root.syncExternalText && input.text !== root.externalText) {
        root.triggerSubmit()
      }
    }
  }
}
