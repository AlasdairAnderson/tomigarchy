import QtQuick
import qs.Commons as Commons

CompanionButton {
  id: root

  property var choiceData: null

  readonly property string styleKind: root.choiceData && typeof root.choiceData.style === "string"
    ? root.choiceData.style
    : "neutral"

  variant: root.styleKind === "urgent"
    ? "urgent"
    : (root.styleKind === "accent" ? "accent" : "subtle")
  text: root.choiceData && root.choiceData.label !== undefined ? String(root.choiceData.label) : ""
  horizontalPadding: Commons.Style.space(14)
  buttonHeight: Commons.Style.space(24)
  buttonRadius: Commons.Style.space(4)
  compact: true
}
