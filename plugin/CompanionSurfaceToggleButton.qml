import QtQuick
import qs.Commons as Commons

CompanionButton {
  id: root

  property var controller: null
  property bool detached: false
  property bool dockOnly: false

  readonly property bool isDockState: root.dockOnly || root.detached

  text: root.isDockState ? "Dock to Bar" : "Detach to Desktop"
  variant: "subtle"
  active: root.isDockState
  compact: true
  buttonHeight: Commons.Style.space(22)
  horizontalPadding: Commons.Style.space(12)
  buttonRadius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
  onClicked: {
    if (!root.controller) return
    if (root.dockOnly && typeof root.controller.dock === "function") {
      root.controller.dock()
    } else if (typeof root.controller.toggleDetached === "function") {
      root.controller.toggleDetached()
    }
  }
}
