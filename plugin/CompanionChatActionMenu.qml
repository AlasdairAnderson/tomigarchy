import QtQuick
import qs.Commons as Commons
import "ChatListHelpers.js" as ChatHelpers

Item {
  id: root

  property var controller: null
  property var subject: null
  property var providersList: []
  property bool hasDiffCommand: false
  property bool engineConnected: true
  property string scratchWorkspaceDir: ""
  property string uiFont: Commons.Style.font.family
  property bool open: false
  property real anchorY: 0
  property bool forkSubmenuOpen: false

  readonly property var menuModel: ChatHelpers.buildChatMenuActions(root.subject, {
    hasDiffCommand: root.hasDiffCommand,
    providers: root.providersList,
    engineConnected: root.engineConnected,
    scratchWorkspaceDir: root.scratchWorkspaceDir
  })
  readonly property bool hasVisibleLifecycleActions: {
    var items = root.menuModel && root.menuModel.lifecycle ? root.menuModel.lifecycle : []
    for (var i = 0; i < items.length; i++) {
      if (items[i] && items[i].visible) return true
    }
    return false
  }

  signal closed()
  signal settled(string subjectId)
  signal promoteRequested(var subject)

  visible: root.open && root.subject !== null
  z: 100

  function openForSubject(subj, yPos) {
    if (!subj) return
    root.subject = subj
    root.anchorY = typeof yPos === "number" && isFinite(yPos) ? Math.max(0, yPos) : 0
    root.forkSubmenuOpen = false
    root.open = true
  }

  function closeMenu() {
    root.open = false
    root.forkSubmenuOpen = false
    root.closed()
  }

  function triggerLifecycle(actionId) {
    if (!root.subject) return
    var sid = root.subject.id
    if (actionId === "promote") {
      var targetSubject = root.subject
      root.closeMenu()
      root.promoteRequested(targetSubject)
      return
    }
    if (actionId === "fork") {
      if (root.menuModel.forkTargets.length > 0) {
        root.forkSubmenuOpen = !root.forkSubmenuOpen
        return
      }
      if (root.controller && typeof root.controller.forkSubject === "function") {
        root.controller.forkSubject(sid, "", "")
      }
      root.closeMenu()
      return
    }
    if (actionId === "settle") {
      if (root.controller && typeof root.controller.settleSubject === "function") {
        root.controller.settleSubject(sid, function(ok) {
          if (ok) {
            root.settled(sid)
          }
        })
      }
      root.closeMenu()
      return
    }
    if (actionId === "unsettle") {
      if (root.controller && typeof root.controller.unsettleSubject === "function") {
        root.controller.unsettleSubject(sid)
      }
      root.closeMenu()
      return
    }
    if (actionId === "resume") {
      if (root.controller && typeof root.controller.resumeSubject === "function") {
        var ctrl = root.controller
        ctrl.resumeSubject(sid, "", function(ok, errMsg) {
          if (!ok && typeof ctrl.showToast === "function") {
            ctrl.showToast(errMsg || "Could not restore session", "error", "auto")
          }
        })
      }
      root.closeMenu()
      return
    }
    if (actionId === "stop" && root.controller && typeof root.controller.stopSubject === "function") {
      root.controller.stopSubject(sid)
    }
    root.closeMenu()
  }

  function triggerForkToAccount(targetInstanceId, targetProviderId) {
    if (!root.subject) return
    if (root.controller && typeof root.controller.forkSubject === "function") {
      root.controller.forkSubject(root.subject.id, targetInstanceId || "", targetProviderId || "")
    }
    root.closeMenu()
  }

  function triggerShortcut(actionId) {
    if (!root.subject) return
    if (root.controller && typeof root.controller.executeWorkspaceShortcut === "function") {
      root.controller.executeWorkspaceShortcut(root.subject, actionId)
    }
    root.closeMenu()
  }

  component MenuRow: Rectangle {
    id: menuRow
    property string actionId: ""
    property string label: ""
    property bool destructive: false
    property bool hasSubmenu: false
    property bool submenuOpen: false
    signal triggered()

    objectName: "chatMenuAction_" + menuRow.actionId
    width: parent ? parent.width : 0
    height: Commons.Style.space(26)
    radius: Commons.Style.space(4)
    color: rowMouse.pressed
      ? Commons.Util.alpha(menuRow.destructive ? Commons.Color.urgent : Commons.Color.accent, 0.26)
      : (rowMouse.containsMouse
        ? Commons.Util.alpha(menuRow.destructive ? Commons.Color.urgent : Commons.Color.accent, 0.16)
        : Commons.Util.alpha(Commons.Color.background, 0.0))

    Behavior on color {
      ColorAnimation { duration: 100 }
    }

    Row {
      anchors.fill: parent
      anchors.leftMargin: Commons.Style.space(8)
      anchors.rightMargin: Commons.Style.space(8)
      spacing: Commons.Style.space(6)

      Text {
        width: parent.width - (menuRow.hasSubmenu ? Commons.Style.space(16) : 0)
        anchors.verticalCenter: parent.verticalCenter
        text: menuRow.label
        color: menuRow.destructive ? Commons.Color.urgent : Commons.Color.foreground
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: menuRow.destructive
        elide: Text.ElideRight
      }

      Text {
        visible: menuRow.hasSubmenu
        anchors.verticalCenter: parent.verticalCenter
        text: menuRow.submenuOpen ? "▾" : "▸"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }
    }

    MouseArea {
      id: rowMouse
      objectName: "chatMenuActionMouse_" + menuRow.actionId
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: menuRow.triggered()
    }
  }

  // Backdrop click-away dismiss layer
  MouseArea {
    objectName: "chatActionMenuBackdrop"
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: root.closeMenu()
  }

  // Menu Surface
  Rectangle {
    id: menuCard
    objectName: "chatActionMenuCard"
    width: Math.min(parent.width - Commons.Style.space(8), Commons.Style.space(228))
    implicitHeight: menuCol.implicitHeight + Commons.Style.space(10)
    x: Math.max(Commons.Style.space(4), parent.width - width - Commons.Style.space(4))
    y: {
      var maxY = Math.max(0, root.height - implicitHeight - Commons.Style.space(4))
      return Math.max(0, Math.min(root.anchorY, maxY))
    }
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
    }

    Column {
      id: menuCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Commons.Style.space(5)
      spacing: Commons.Style.space(2)

      // Section 1: Engine-Backed Lifecycle Actions
      Text {
        visible: root.hasVisibleLifecycleActions
        text: "SESSION ACTIONS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        leftPadding: Commons.Style.space(6)
        topPadding: Commons.Style.space(2)
        bottomPadding: Commons.Style.space(2)
      }

      Repeater {
        model: root.menuModel.lifecycle

        Column {
          id: lifeEntry
          required property var modelData
          visible: Boolean(modelData && modelData.visible)
          width: parent.width
          spacing: Commons.Style.space(2)

          MenuRow {
            actionId: lifeEntry.modelData.id
            label: lifeEntry.modelData.label
            destructive: Boolean(lifeEntry.modelData.destructive)
            hasSubmenu: Boolean(lifeEntry.modelData.hasSubmenu)
            submenuOpen: root.forkSubmenuOpen
            onTriggered: root.triggerLifecycle(lifeEntry.modelData.id)
          }

          // Inline Fork Target Account Picker
          Column {
            visible: lifeEntry.modelData.id === "fork" && root.forkSubmenuOpen && root.menuModel.forkTargets.length > 0
            width: parent.width
            leftPadding: Commons.Style.space(10)
            spacing: Commons.Style.space(2)

            Repeater {
              model: root.menuModel.forkTargets

              Rectangle {
                id: forkTargetBtn
                required property var modelData
                objectName: "chatMenuForkTarget_" + modelData.instanceId
                width: parent.width - Commons.Style.space(10)
                height: Commons.Style.space(24)
                radius: Commons.Style.space(4)
                color: forkTargetMouse.pressed
                  ? Commons.Util.alpha(Commons.Color.accent, 0.28)
                  : (forkTargetMouse.containsMouse
                    ? Commons.Util.alpha(Commons.Color.accent, 0.18)
                    : Commons.Util.alpha(Commons.Color.foreground, 0.05))

                Behavior on color {
                  ColorAnimation { duration: 100 }
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.leftMargin: Commons.Style.space(8)
                  anchors.rightMargin: Commons.Style.space(8)
                  text: forkTargetBtn.modelData.label + (forkTargetBtn.modelData.isCurrent ? " (current)" : "")
                  color: forkTargetBtn.modelData.isCurrent ? Commons.Color.muted : Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  elide: Text.ElideRight
                }

                MouseArea {
                  id: forkTargetMouse
                  objectName: "chatMenuForkTargetMouse_" + forkTargetBtn.modelData.instanceId
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.triggerForkToAccount(forkTargetBtn.modelData.instanceId, forkTargetBtn.modelData.providerId)
                }
              }
            }
          }
        }
      }

      Rectangle {
        visible: root.hasVisibleLifecycleActions
        width: parent.width
        height: 1
        color: Commons.Util.alpha(Commons.Color.foreground, 0.12)
      }

      // Section 2: Plugin-Local Workspace Developer Shortcuts
      Text {
        text: "WORKSPACE SHORTCUTS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        leftPadding: Commons.Style.space(6)
        topPadding: Commons.Style.space(2)
        bottomPadding: Commons.Style.space(2)
      }

      Repeater {
        model: root.menuModel.shortcuts

        MenuRow {
          required property var modelData
          visible: Boolean(modelData && modelData.visible)
          actionId: modelData.id
          label: modelData.label
          onTriggered: root.triggerShortcut(modelData.id)
        }
      }
    }
  }
}
