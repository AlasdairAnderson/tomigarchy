import QtQuick
import qs.Commons as Commons

CompanionButton {
  id: root

  signal closeRequested()

  text: "✕"
  variant: "subtle"
  compact: true
  bold: false
  buttonHeight: Commons.Style.space(22)
  width: Commons.Style.space(22)
  buttonRadius: width / 2
  horizontalPadding: 0
  onClicked: root.closeRequested()
}
