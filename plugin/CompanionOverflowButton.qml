import QtQuick
import qs.Commons as Commons

CompanionButton {
  id: root

  text: "⋯"
  variant: "subtle"
  compact: true
  buttonHeight: Commons.Style.space(22)
  width: Commons.Style.space(22)
  buttonRadius: Commons.Style.space(4)
  horizontalPadding: 0
  fontPixelSize: Commons.Style.font.body
}
