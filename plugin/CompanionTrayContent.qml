import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as AvatarLoader
import "SessionState.js" as SessionState
import "ProviderHelpers.js" as ProviderHelpers

FocusScope {
  id: root
  readonly property bool pickerOpen: settingsView.pickerOpen || chatsView.pickerOpen
  focus: true
  Keys.priority: Keys.AfterItem

  property var controller: null
  signal closeRequested()

  CompanionClientStore {
    id: defaultStore
    snapshot: root.snapshot
    detached: root.detached
    activeChats: SessionState.getActiveChats(root.snapshot)
  }

  readonly property var effectiveController: root.controller || defaultStore
  readonly property bool inNewSessionView: chatsView.inNewSessionView
  readonly property bool inSessionDetailPage: root.inConversationView || root.inNewSessionView

  property var snapshot: controller ? controller.snapshot : null
  readonly property string companionState: controller ? controller.companionState : "stale"
  readonly property string companionSummary: controller ? controller.companionSummary : "Offline · Stale"
  readonly property var activeAvatarManifest: controller ? controller.activeAvatarManifest : null
  readonly property var availablePacks: controller ? controller.availablePacks : []
  readonly property string selectedAvatarId: controller ? controller.selectedAvatarId : ""
  readonly property bool detached: controller ? !!controller.detached : false
  readonly property string uiFont: controller && controller.bar ? controller.bar.fontFamily : Commons.Style.font.family

  readonly property string requestedTab: effectiveController && typeof effectiveController.activeTab === "string"
    ? effectiveController.activeTab
    : "chats"
  readonly property string effectiveTab: SessionState.resolveEffectiveTab(root.detached, root.requestedTab)
  readonly property string selectedSubjectId: effectiveController && typeof effectiveController.selectedSubjectId === "string"
    ? effectiveController.selectedSubjectId
    : ""

  // Surface & navigation introspection properties
  readonly property bool tabBarVisible: !root.detached
  readonly property bool chatsTabVisible: root.effectiveTab === "chats"
  readonly property bool avatarsTabVisible: !root.detached && root.effectiveTab === "avatars"
  readonly property bool settingsTabVisible: !root.detached && root.effectiveTab === "settings"
  readonly property bool inConversationView: chatsView.inConversationView
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property var unhealthyProvidersList: ProviderHelpers.unhealthyProviders(root.providersList)
  readonly property int providerIssueCount: root.unhealthyProvidersList.length
  readonly property bool providerAlertVisible: root.providerIssueCount > 0
  property double tooltipNowMs: Date.now()
  readonly property string providerIssuesTooltip: ProviderHelpers.providerIssuesTooltip(root.providersList, root.tooltipNowMs)
  property bool settingsIssueBadgeHovered: false
  readonly property bool settingsIssueTooltipVisible: root.providerAlertVisible && (root.settingsIssueBadgeHovered || chatsView.detachedSettingsBadgeHovered)
  onSettingsIssueTooltipVisibleChanged: {
    if (settingsIssueTooltipVisible) {
      root.tooltipNowMs = Date.now()
    }
  }
  readonly property string detailLastFocusedControl: chatsView.detailLastFocusedControl
  readonly property bool newChatInputFocused: chatsView.newChatInputFocused

  function applyPendingFocus(fallbackToRoot) {
    var intent = controller && typeof controller.pendingFocusIntent === "string"
      ? controller.pendingFocusIntent
      : ""
    var reqId = controller && typeof controller.pendingFocusRequestId === "string"
      ? controller.pendingFocusRequestId
      : ""
    var applied = false
    if (intent === "chat_response") {
      if (root.inConversationView) {
        chatsView.focusActiveChatResponse(reqId)
        applied = true
      }
    } else if (intent === "new_chat") {
      if (!root.inConversationView && root.chatsTabVisible) {
        chatsView.openAndFocusNewChat()
        applied = true
      }
    }
    if (applied) {
      if (controller && typeof controller.clearPendingFocus === "function") {
        controller.clearPendingFocus()
      }
      return true
    }
    if (fallbackToRoot !== false) {
      root.forceActiveFocus()
    }
    return false
  }

  function schedulePendingFocus() {
    if (root.controller && root.controller.pendingFocusIntent !== "") {
      Qt.callLater(function() { root.applyPendingFocus(false) })
    }
  }

  Connections {
    target: root.controller
    function onFocusRequestSeqChanged() { root.schedulePendingFocus() }
  }

  Component.onCompleted: root.schedulePendingFocus()

  function selectTab(tabName) {
    var nextTab = SessionState.resolveEffectiveTab(root.detached, tabName)
    if (effectiveController && typeof effectiveController.selectTab === "function") {
      effectiveController.selectTab(nextTab)
    }
  }

  function selectSubject(subjectId) {
    if (effectiveController && typeof effectiveController.selectSubject === "function") {
      effectiveController.selectSubject(subjectId)
    }
  }

  function clearSelectedSubject() {
    if (effectiveController && typeof effectiveController.clearSelectedSubject === "function") {
      effectiveController.clearSelectedSubject()
    }
  }

  function openSettings() {
    if (controller && typeof controller.openSettingsTab === "function") {
      controller.openSettingsTab()
    } else {
      selectTab("settings")
    }
  }

  implicitHeight: root.inSessionDetailPage ? Commons.Style.space(560) : trayColumn.implicitHeight

  Keys.onPressed: function(event) {
    if (root.chatsTabVisible && !root.inSessionDetailPage && chatsView.handleListKey(event.key, event.modifiers)) {
      event.accepted = true
    }
  }

  // ========================================================= MENU VIEW
  Flickable {
    id: menuFlickable
    anchors.fill: parent
    contentHeight: trayColumn.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
      id: trayColumn
      width: parent.width
      spacing: Commons.Style.space(10)

      // =====================================================================
      // Docked Hero Header (Docked Tomigarchy only)
      // =====================================================================
      Item {
        id: dockedHero
        objectName: "dockedHero"
        visible: !root.detached
        width: parent.width
        implicitHeight: visible ? Math.max(heroAvatar.implicitHeight, heroInfo.implicitHeight) : 0

        CompanionAvatar {
          id: heroAvatar
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          manifest: root.activeAvatarManifest
          stateName: root.companionState
          activityHint: root.controller ? root.controller.companionActivityHint : ""
          reducedMotion: root.controller ? root.controller.reducedMotion : false
          targetSize: Commons.Style.space(44)
        }

        Column {
          id: heroInfo
          anchors.left: heroAvatar.right
          anchors.leftMargin: Commons.Style.space(12)
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Commons.Style.space(4)

          Item {
            id: heroTitleRow
            width: parent.width
            implicitHeight: Math.max(heroTitleText.implicitHeight, heroSurfaceToggle.implicitHeight)

            Text {
              id: heroTitleText
              anchors.left: parent.left
              anchors.right: heroSurfaceToggle.left
              anchors.rightMargin: Commons.Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: root.activeAvatarManifest ? root.activeAvatarManifest.name : AvatarLoader.DEFAULT_FALLBACK_AVATAR_NAME
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.heading
              font.bold: true
              elide: Text.ElideRight
            }

            // Surface Detach / Dock Toggle (Docked Tomigarchy header)
            CompanionSurfaceToggleButton {
              id: heroSurfaceToggle
              objectName: "surfaceToggleButton"
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              controller: root.effectiveController
              detached: root.detached
              uiFont: root.uiFont
            }
          }

          Row {
            id: heroStatusRow
            width: parent.width
            spacing: Commons.Style.space(6)

            CompanionConnectionBadge {
              id: heroConnBadge
              anchors.verticalCenter: parent.verticalCenter
              connected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              uiFont: root.uiFont
            }

            Text {
              width: Math.max(0, heroStatusRow.width - heroConnBadge.width - heroStatusRow.spacing)
              text: root.companionSummary
              color: root.companionState === "attention"
                ? Commons.Color.urgent
                : (root.companionState === "failed"
                  ? Commons.Color.urgent
                  : (root.companionState === "unread_outcome" || root.companionState === "unread"
                    ? Commons.Color.accent
                    : Commons.Color.muted))
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.body
              elide: Text.ElideRight
              anchors.verticalCenter: parent.verticalCenter
            }
          }
        }
      }

      // =====================================================================
      // 3-Tab Top Navigation Header (Docked-Only; omitted when Detached)
      // =====================================================================
      Rectangle {
        id: dockedTabBar
        objectName: "dockedTabBar"
        visible: root.tabBarVisible
        width: parent.width
        height: visible ? Commons.Style.space(32) : 0
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.05)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

        Row {
          anchors.fill: parent
          anchors.margins: Commons.Style.space(3)
          spacing: Commons.Style.space(4)

          Repeater {
            model: [
              { id: "chats", icon: "\uf086", label: "Sessions" },
              { id: "avatars", icon: "\uf477", label: "Avatars" },
              { id: "settings", icon: "\uf013", label: "Settings" }
            ]

            CompanionButton {
              id: tabBtn
              required property var modelData
              readonly property bool isActive: root.effectiveTab === modelData.id
              readonly property bool isSettingsTab: modelData.id === "settings"
              readonly property bool showIssueBadge: tabBtn.isSettingsTab && root.providerAlertVisible
              objectName: "tabButton_" + modelData.id
              width: Math.floor((dockedTabBar.width - Commons.Style.space(14)) / 3)
              buttonHeight: dockedTabBar.height - Commons.Style.space(6)
              buttonRadius: Commons.Style.cornerRadius > 0
                ? Math.max(Commons.Style.space(2), Commons.Style.cornerRadius - Commons.Style.space(2))
                : Commons.Style.space(4)
              variant: isActive ? "subtle" : "ghost"
              active: isActive
              iconText: modelData.icon
              iconPixelSize: Commons.Style.font.iconSmall || Commons.Style.font.bodySmall || Commons.Style.font.caption
              text: modelData.label
              uiFont: root.uiFont
              bold: isActive
              elideMode: Text.ElideRight
              trailingReserve: tabBtn.showIssueBadge && settingsIssueBadgeLoader.item
                ? (settingsIssueBadgeLoader.item.width + Commons.Style.space(4))
                : 0
              mouseAreaObjectName: "tabMouseArea_" + modelData.id
              onClicked: root.selectTab(modelData.id)

              // Compact issue-count warning badge instantiated only on the Settings tab
              Loader {
                id: settingsIssueBadgeLoader
                active: tabBtn.isSettingsTab
                z: 10
                anchors.right: parent.right
                anchors.rightMargin: Commons.Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                sourceComponent: Component {
                  CompanionProviderIssueBadge {
                    objectName: "settingsIssueBadge"
                    textObjectName: "settingsIssueBadgeText"
                    mouseAreaObjectName: "settingsIssueBadgeMouseArea"
                    count: root.providerIssueCount
                    clickable: true
                    filled: true
                    uiFont: root.uiFont
                    onBadgeHoveredChanged: root.settingsIssueBadgeHovered = badgeHovered
                    onClicked: root.openSettings()
                  }
                }
              }
            }
          }
        }
      }

      // =====================================================================
      // Tab Content Area (Asymmetric: Chats only when Detached)
      // =====================================================================
      CompanionChatsView {
        id: chatsView
        conversationHeight: Math.max(Commons.Style.space(240), root.height - dockedHero.implicitHeight - dockedTabBar.height - Commons.Style.space(30))
        visible: root.chatsTabVisible
        width: parent.width
        controller: root.effectiveController
        snapshot: root.snapshot
        providerIssueCount: root.providerIssueCount
        detached: root.detached
        uiFont: root.uiFont
        selectedSubjectId: root.selectedSubjectId
        onOpenSettingsRequested: root.openSettings()
        onSelectSubjectRequested: function(subjectId) { root.selectSubject(subjectId) }
        onClearSelectedSubjectRequested: root.clearSelectedSubject()
        onCloseRequested: root.closeRequested()
      }

      CompanionAvatarsView {
        id: avatarsView
        visible: root.avatarsTabVisible
        width: parent.width
        controller: root.effectiveController
        availablePacks: root.availablePacks
        selectedAvatarId: root.selectedAvatarId
        activeAvatarManifest: root.activeAvatarManifest
        companionState: root.companionState
        uiFont: root.uiFont
      }

      CompanionSettingsView {
        id: settingsView
        visible: root.settingsTabVisible
        width: parent.width
        controller: root.effectiveController
        snapshot: root.snapshot
        providerIssueCount: root.providerIssueCount
        uiFont: root.uiFont
      }
    }
  }

  // Live 1s countdown refresh only while the Settings issue tooltip is visible
  Timer {
    id: settingsIssueTooltipTimer
    interval: 1000
    repeat: true
    running: root.settingsIssueTooltipVisible
    onTriggered: root.tooltipNowMs = Date.now()
  }

  // Hover tooltip for Settings issue-count badge (non-clipped overlay)
  Rectangle {
    id: settingsIssueTooltip
    objectName: "settingsIssueTooltip"
    visible: root.settingsIssueTooltipVisible
    z: 300
    anchors.right: parent.right
    anchors.rightMargin: Commons.Style.space(4)
    y: Math.max(
      Commons.Style.space(4),
      (root.tabBarVisible
        ? (dockedHero.implicitHeight + dockedTabBar.height + Commons.Style.space(14))
        : Commons.Style.space(26)) - menuFlickable.contentY
    )
    width: Math.min(
      Math.max(Commons.Style.space(160), root.width - Commons.Style.space(8)),
      settingsIssueTooltipText.implicitWidth + Commons.Style.space(16)
    )
    implicitHeight: settingsIssueTooltipText.implicitHeight + Commons.Style.space(12)
    height: implicitHeight
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
    color: Commons.Color.background
    border.width: 1
    border.color: Commons.Color.urgent

    Text {
      id: settingsIssueTooltipText
      objectName: "settingsIssueTooltipText"
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.margins: Commons.Style.space(8)
      text: root.providerIssuesTooltip
      color: Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      wrapMode: Text.WordWrap
    }
  }

  // Non-layout-shifting latest-wins overlay toast pill
  CompanionToast {
    id: trayToast
    objectName: "trayToast"
    z: 200
    anchors.bottom: parent.bottom
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottomMargin: Commons.Style.space(6)
    maxWidth: Math.max(Commons.Style.space(180), root.width - Commons.Style.space(16))
    uiFont: root.uiFont
    mouseAreaObjectName: "trayToastMouseArea"
    toastData: {
      var t = root.effectiveController && root.effectiveController.activeToast ? root.effectiveController.activeToast : null
      if (!t || t.surface === "pet") return null
      return t
    }
    onDismissRequested: {
      if (root.effectiveController && typeof root.effectiveController.dismissToast === "function") {
        root.effectiveController.dismissToast()
      }
    }
  }
}
