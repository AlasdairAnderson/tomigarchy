import QtQuick
import qs.Commons as Commons

CompanionButton {
  id: root

  property var shell: null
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
    if (!root.shell) return
    if (root.dockOnly && typeof root.shell.dock === "function") {
      root.shell.dock()
    } else if (typeof root.shell.toggleDetached === "function") {
      root.shell.toggleDetached()
    }
  }
}
