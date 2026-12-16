import QtQuick
import QtQuick.Dialogs
import QtCore
import qs.Commons as Commons
import "SessionPresentation.js" as SessionPresentation

Item {
  id: root

  property var controller: null
  property var subject: null
  property string scratchWorkspaceDir: ""
  property string uiFont: Commons.Style.font.family
  property bool open: false

  property string sourceFolder: ""
  property string chosenParentDir: ""
  property string errorText: ""
  property bool submitting: false

  readonly property bool pickerOpen: folderPicker.visible
  readonly property url homeFolder: StandardPaths.writableLocation(StandardPaths.HomeLocation)

  readonly property string trimmedName: nameInput.text.trim()
  readonly property string folderSegment: sanitizeFolderSegment(root.trimmedName)
  readonly property bool hasAlternateParent: root.chosenParentDir.trim() !== ""
  readonly property string resolvedDestination: {
    if (!root.hasAlternateParent) return root.sourceFolder
    var parent = SessionPresentation.normalizePath(root.chosenParentDir)
    if (!parent || !root.folderSegment) return ""
    return (parent === "/" ? "" : parent) + "/" + root.folderSegment
  }
  readonly property bool isInPlace: {
    if (!root.hasAlternateParent) return true
    var src = SessionPresentation.normalizePath(root.sourceFolder)
    var dst = SessionPresentation.normalizePath(root.resolvedDestination)
    return src !== "" && dst !== "" && src === dst
  }
  readonly property string validationError: {
    if (!root.open) return ""
    if (!root.sourceFolder) return "Scratch folder is unavailable."
    if (root.trimmedName === "") return "Enter a project name."
    if (root.hasAlternateParent && root.folderSegment === "") {
      return "Enter a valid folder name."
    }
    if (!root.isInPlace && root.resolvedDestination !== "") {
      var src = SessionPresentation.normalizePath(root.sourceFolder)
      var dst = SessionPresentation.normalizePath(root.resolvedDestination)
      var scratchRoot = SessionPresentation.normalizePath(root.scratchWorkspaceDir)
      if (scratchRoot !== "" && dst === scratchRoot) {
        return "Destination cannot be the Scratch root folder."
      }
      if (src !== "" && dst.indexOf(src + "/") === 0) {
        return "Destination cannot be inside the current Scratch folder."
      }
    }
    return ""
  }
  readonly property bool canSubmit: !root.submitting && root.subject !== null && root.validationError === ""
  readonly property string destinationPathText: root.resolvedDestination !== ""
    ? root.resolvedDestination
    : root.sourceFolder
  readonly property string destinationExplanation: {
    var displayName = root.trimmedName !== "" ? root.trimmedName : "this project"
    if (root.isInPlace) {
      return "Keeps files in place in this folder, preserves conversation history, adds \"" +
        displayName + "\" to Tomigarchy, and excludes it from Scratch cleanup."
    }
    return "Moves files from the Scratch folder to " + root.resolvedDestination +
      ", preserves conversation history, and adds \"" + displayName + "\" to Tomigarchy."
  }

  signal closed()
  signal promoted(var subject, string workspaceDir, string projectName)

  visible: root.open && root.subject !== null
  z: 120

  function sanitizeFolderSegment(raw) {
    var s = String(raw || "").trim()
    if (!s) return ""
    s = s.replace(/[\/\\]+/g, "-").replace(/^\.+|\.+$/g, "").trim()
    if (s === "" || s === "." || s === "..") return ""
    return s
  }

  function folderBasename(path) {
    var norm = SessionPresentation.normalizePath(path)
    if (!norm || norm === "/") return ""
    var idx = norm.lastIndexOf("/")
    return idx >= 0 ? norm.slice(idx + 1) : norm
  }

  function defaultNameForSubject(subj) {
    if (subj && typeof subj.title === "string" && subj.title.trim() !== "") {
      return subj.title.trim()
    }
    var base = folderBasename(subj && subj.workspaceDir ? subj.workspaceDir : "")
    return base || "New Project"
  }

  function openForSubject(subj) {
    if (!subj) return
    root.subject = subj
    root.sourceFolder = SessionPresentation.normalizePath(subj.workspaceDir || "")
    root.chosenParentDir = ""
    root.errorText = ""
    root.submitting = false
    nameInput.text = root.defaultNameForSubject(subj)
    root.open = true
    Qt.callLater(function() {
      if (root.open) nameInput.focusInput()
    })
  }

  function cancelDialog() {
    if (root.submitting) return
    root.open = false
    root.errorText = ""
    root.chosenParentDir = ""
    root.closed()
  }

  function chooseDestinationFolder() {
    if (root.submitting) return
    folderPicker.open()
  }

  function setDestinationParent(path) {
    var norm = SessionPresentation.normalizePath(path)
    root.chosenParentDir = norm
    root.errorText = ""
  }

  function resetToExistingFolder() {
    if (root.submitting) return
    root.chosenParentDir = ""
    root.errorText = ""
  }

  function submitPromotion() {
    if (!root.canSubmit || !root.subject) return
    if (!root.controller || typeof root.controller.promoteSubject !== "function") {
      root.errorText = "Promotion is unavailable right now."
      return
    }
    root.errorText = ""
    root.submitting = true
    var targetSubject = root.subject
    var targetName = root.trimmedName
    var targetDest = root.isInPlace ? "" : root.resolvedDestination
    var expectedWorkspace = root.isInPlace ? root.sourceFolder : root.resolvedDestination

    root.controller.promoteSubject(targetSubject.id, targetName, targetDest, function(ok, errMsg, parsed) {
      root.submitting = false
      if (ok) {
        var finalDir = (parsed && parsed.result && parsed.result.workspaceDir)
          ? String(parsed.result.workspaceDir)
          : expectedWorkspace
        var finalName = (parsed && parsed.result && parsed.result.name)
          ? String(parsed.result.name)
          : targetName
        root.open = false
        root.errorText = ""
        root.chosenParentDir = ""
        root.promoted(targetSubject, finalDir, finalName)
        root.closed()
      } else {
        root.errorText = (errMsg && String(errMsg).trim() !== "")
          ? String(errMsg).trim()
          : "Could not turn Scratch session into a project."
      }
    })
  }

  FolderDialog {
    id: folderPicker
    currentFolder: root.homeFolder
    title: "Choose destination folder"
    onAccepted: {
      var url = String(selectedFolder)
      if (!url.startsWith("file:///")) {
        root.errorText = "Choose a local folder."
        return
      }
      root.setDestinationParent(decodeURIComponent(url.slice(7)))
    }
  }

  // Backdrop click-away dismiss layer
  MouseArea {
    objectName: "promoteProjectBackdrop"
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: root.cancelDialog()
  }

  Rectangle {
    id: dialogCard
    objectName: "promoteProjectCard"
    width: Math.min(parent.width - Commons.Style.space(16), Commons.Style.space(340))
    height: Math.min(parent.height - Commons.Style.space(16), dialogFlick.contentHeight + Commons.Style.space(20))
    anchors.centerIn: parent
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(8)
    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.22)
    clip: true

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
    }

    Flickable {
      id: dialogFlick
      anchors.fill: parent
      anchors.margins: Commons.Style.space(10)
      contentWidth: width
      contentHeight: dialogCol.implicitHeight
      clip: true
      interactive: contentHeight > height

      Column {
        id: dialogCol
        width: parent.width
        spacing: Commons.Style.space(8)

        // Header
        Row {
          width: parent.width
          spacing: Commons.Style.space(6)

          Text {
            width: parent.width - closeBtn.width - Commons.Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            text: "Turn into project"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.body
            font.bold: true
            elide: Text.ElideRight
          }

          CompanionCloseButton {
            id: closeBtn
            objectName: "promoteProjectCloseBtn"
            disabled: root.submitting
            onClicked: root.cancelDialog()
          }
        }

        // Project name
        Column {
          width: parent.width
          spacing: Commons.Style.space(4)

          Text {
            text: "Project name"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          CompanionTextInput {
            id: nameInput
            objectName: "promoteProjectNameInput"
            width: parent.width
            placeholder: "Project name"
            highlightOnFocus: true
            uiFont: root.uiFont
            onTextEdited: root.errorText = ""
            onSubmitted: root.submitPromotion()
            onEscapePressed: root.cancelDialog()
          }
        }

        // Destination controls
        Column {
          width: parent.width
          spacing: Commons.Style.space(4)

          Row {
            width: parent.width
            spacing: Commons.Style.space(6)

            Text {
              width: parent.width - destBtnRow.width - Commons.Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              text: root.isInPlace ? "Destination · Existing folder" : "Destination · Move folder"
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }

            Row {
              id: destBtnRow
              spacing: Commons.Style.space(4)

              CompanionButton {
                objectName: "promoteProjectUseExistingBtn"
                visible: root.hasAlternateParent
                text: "Use existing"
                variant: "ghost"
                compact: true
                disabled: root.submitting
                uiFont: root.uiFont
                onClicked: root.resetToExistingFolder()
              }

              CompanionButton {
                objectName: "promoteProjectChooseFolderBtn"
                text: "Choose folder…"
                variant: "subtle"
                compact: true
                disabled: root.submitting
                uiFont: root.uiFont
                onClicked: root.chooseDestinationFolder()
              }
            }
          }

          // Destination explanation box
          Rectangle {
            objectName: "promoteProjectDestinationBox"
            width: parent.width
            implicitHeight: destInfoCol.implicitHeight + Commons.Style.space(12)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.foreground, 0.05)
            border.width: 1
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.12)

            Column {
              id: destInfoCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Commons.Style.space(6)
              spacing: Commons.Style.space(4)

              Text {
                objectName: "promoteProjectDestinationPath"
                width: parent.width
                text: root.destinationPathText
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
                wrapMode: Text.WrapAnywhere
              }

              Text {
                objectName: "promoteProjectDestinationHint"
                width: parent.width
                text: root.destinationExplanation
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                wrapMode: Text.WordWrap
              }
            }
          }
        }

        // Recoverable error / validation banner
        Rectangle {
          objectName: "promoteProjectErrorBanner"
          visible: root.errorText !== "" || root.validationError !== ""
          width: parent.width
          implicitHeight: errorLabel.implicitHeight + Commons.Style.space(10)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.urgent, 0.16)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.urgent, 0.45)

          Text {
            id: errorLabel
            objectName: "promoteProjectErrorText"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Commons.Style.space(5)
            text: root.errorText !== "" ? root.errorText : root.validationError
            color: Commons.Color.urgent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            wrapMode: Text.WordWrap
          }
        }

        // Footer buttons
        Row {
          width: parent.width
          layoutDirection: Qt.RightToLeft
          spacing: Commons.Style.space(6)

          CompanionButton {
            objectName: "promoteProjectConfirmBtn"
            text: "Turn into project"
            busyText: "Turning into project…"
            variant: "accent"
            busy: root.submitting
            disabled: !root.canSubmit
            uiFont: root.uiFont
            onClicked: root.submitPromotion()
          }

          CompanionButton {
            objectName: "promoteProjectCancelBtn"
            text: "Cancel"
            variant: "subtle"
            disabled: root.submitting
            uiFont: root.uiFont
            onClicked: root.cancelDialog()
          }
        }
      }
    }
  }
}
