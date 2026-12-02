import QtQuick
import Quickshell.Io
import "AvatarLoader.js" as Helpers

QtObject {
  id: registry

  property string userAvatarsDir: ""
  property string pluginSourceDir: ""
  property var runCliJsonFn: null

  property var availablePacks: []
  property string selectedAvatarId: Helpers.DEFAULT_FALLBACK_AVATAR_ID
  property var activeAvatarManifest: null

  property var _bundledStarterPack: null
  property var _knownDiskUserPackIds: ({})
  property string _lastUserAvatarsSignature: ""
  property int _avatarReloadSeq: 0
  property bool _probeInFlight: false
  property bool _probeQueued: false
  property bool _probeForceQueued: false
  property bool _scanInFlight: false
  property bool _scanQueued: false

  signal settingsSaveNeeded(bool immediate)

  property Timer _watchDebounce: Timer {
    interval: 120
    repeat: false
    onTriggered: registry.checkUserPacksHotReload(false)
  }

  property Process _dirWatcher: Process {
    command: [
      "bash", "-c",
      'DIR="$1"; mkdir -m 700 -p "$DIR" 2>/dev/null; command -v inotifywait >/dev/null 2>&1 && exec inotifywait -q -m -r -e close_write,moved_to,create,delete --format "%w%f" "$DIR"',
      "avatar-watch", registry.userAvatarsDir
    ]
    stdout: SplitParser {
      onRead: function(line) {
        if (String(line || "").trim() !== "") {
          registry._watchDebounce.restart()
        }
      }
    }
  }

  Component.onDestruction: {
    _watchDebounce.stop()
    if (_dirWatcher.running) {
      _dirWatcher.running = false
    }
  }

  function selectAvatarPack(packId) {
    var normalized = Helpers.normalizeAvatarPackId(packId)
    registry.selectedAvatarId = normalized !== "" ? normalized : Helpers.DEFAULT_FALLBACK_AVATAR_ID
    registry.refreshActiveAvatar()
    registry.settingsSaveNeeded(false)
  }

  function refreshActiveAvatar() {
    var targetId = Helpers.normalizeAvatarPackId(registry.selectedAvatarId)
    if (targetId !== "" && targetId !== registry.selectedAvatarId) {
      registry.selectedAvatarId = targetId
    }
    for (var i = 0; i < registry.availablePacks.length; i++) {
      if (registry.availablePacks[i].manifest.id === registry.selectedAvatarId) {
        registry.activeAvatarManifest = registry.availablePacks[i].manifest
        return
      }
    }
    for (var j = 0; j < registry.availablePacks.length; j++) {
      if (registry.availablePacks[j].manifest.id === Helpers.DEFAULT_FALLBACK_AVATAR_ID) {
        registry.activeAvatarManifest = registry.availablePacks[j].manifest
        return
      }
    }
    if (registry.availablePacks.length > 0) {
      registry.activeAvatarManifest = registry.availablePacks[0].manifest
    }
  }

  function deleteAvatarPack(packId) {
    if (typeof packId !== "string" || packId.trim() === "" || Helpers.isBundledDefaultAvatarId(packId)) {
      return false
    }
    var targetPack = null
    for (var i = 0; i < registry.availablePacks.length; i++) {
      var entry = registry.availablePacks[i]
      if (entry && entry.manifest && entry.manifest.id === packId) {
        targetPack = entry
        break
      }
    }
    if (!targetPack || targetPack.isBundled === true) {
      return false
    }
    if (typeof registry.runCliJsonFn !== "function") {
      return false
    }

    registry.runCliJsonFn("delete-avatar-pack", ["avatars", "delete", packId], function(code, parsed) {
      if (code !== 0 || !parsed || parsed.deleted !== true) {
        return
      }
      var fallbackId = (typeof parsed.fallbackAvatarId === "string" && parsed.fallbackAvatarId !== "")
        ? parsed.fallbackAvatarId
        : Helpers.DEFAULT_FALLBACK_AVATAR_ID

      var nextList = []
      for (var k = 0; k < registry.availablePacks.length; k++) {
        var cur = registry.availablePacks[k]
        if (!cur || !cur.manifest || cur.manifest.id !== packId) {
          nextList.push(cur)
        }
      }
      registry.availablePacks = nextList

      if (registry.selectedAvatarId === packId) {
        registry.selectedAvatarId = fallbackId
        registry.refreshActiveAvatar()
        registry.settingsSaveNeeded(true)
      } else {
        registry.refreshActiveAvatar()
      }
    })
    return true
  }

  function loadBundledStarter() {
    if (!registry.pluginSourceDir) return
    var starterDir = registry.pluginSourceDir + "/avatars/starter"
    loadManifestFromDir(starterDir, true, function(validated) {
      if (validated) {
        registry._bundledStarterPack = { manifest: validated, isBundled: true }
        addPack(validated, true)
      }
    })
  }

  function verifyPackAssets(dirPath, validated, onDone) {
    var assetPaths = []
    if (validated.spriteSheet && typeof validated.spriteSheet === "string") {
      assetPaths.push(validated.spriteSheet)
    }
    var soundKeys = validated.sounds ? Object.keys(validated.sounds) : []
    for (var i = 0; i < soundKeys.length; i++) {
      assetPaths.push(validated.sounds[soundKeys[i]])
    }
    if (assetPaths.length === 0) {
      onDone(true)
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', registry)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    var hasSprite = (validated.spriteSheet && typeof validated.spriteSheet === "string") ? "1" : "0"
    var script = 'BASE=$(readlink -f -- "$1" 2>/dev/null || true); HAS_SPRITE="$2"; shift 2; IDX=0; for f in "$@"; do ' +
      'if [[ -n "$BASE" && -f "$f" && -s "$f" ]]; then REAL=$(readlink -f -- "$f" 2>/dev/null || true); ' +
      'case "$REAL" in "$BASE"/*) ' +
      'if [[ "$HAS_SPRITE" == "1" && "$IDX" -eq 0 ]]; then echo "1"; ' +
      'else SZ=$(stat -c %s -- "$REAL" 2>/dev/null || echo 999999); ' +
      'if [[ "$SZ" -le ' + Helpers.MAX_AVATAR_SOUND_BYTES + ' ]]; then echo "1"; else echo "0"; fi; fi ;; ' +
      '*) echo "0" ;; esac; else echo "0"; fi; IDX=$((IDX+1)); done'
    proc.command = ["bash", "-c", script, "verify", dirPath, hasSprite].concat(assetPaths)
    proc.onExited.connect(function(code) {
      var allValid = false
      if (code === 0 && collector.text) {
        var lines = String(collector.text).trim().split("\n")
        if (lines.length === assetPaths.length) {
          allValid = true
          for (var j = 0; j < assetPaths.length; j++) {
            if (!lines[j] || lines[j].trim() !== "1") {
              allValid = false
              break
            }
          }
        }
      }
      proc.destroy()
      onDone(allValid)
    })
    proc.running = true
  }

  function loadManifestFromDir(dirPath, isBundled, onLoaded) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', registry)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["cat", dirPath + "/avatar.json"]
    proc.onExited.connect(function(code) {
      var rawText = (code === 0 && collector.text) ? String(collector.text) : ""
      proc.destroy()
      if (!rawText) {
        if (typeof onLoaded === "function") onLoaded(null)
        return
      }
      var raw = Helpers.safeJsonParse(rawText, null)
      var validated = Helpers.validateManifest(raw, dirPath)
      if (!validated) {
        if (typeof onLoaded === "function") onLoaded(null)
        return
      }
      validated._reloadToken = registry._avatarReloadSeq
      verifyPackAssets(dirPath, validated, function(allValid) {
        if (allValid) {
          if (typeof onLoaded === "function") {
            onLoaded(validated)
          } else {
            addPack(validated, isBundled)
          }
        } else if (typeof onLoaded === "function") {
          onLoaded(null)
        }
      })
    })
    proc.running = true
  }

  function addPack(manifest, isBundled) {
    var list = registry.availablePacks.slice()
    var effectiveBundled = Boolean(isBundled === true || Helpers.isBundledDefaultAvatarId(manifest.id))
    if (manifest.id === Helpers.DEFAULT_FALLBACK_AVATAR_ID) {
      list = list.filter(function(item) {
        return !(item && item.manifest && Helpers.isLegacyDefaultAvatarId(item.manifest.id))
      })
    }
    for (var i = 0; i < list.length; i++) {
      if (list[i].manifest.id === manifest.id) {
        list[i] = { manifest: manifest, isBundled: Boolean(effectiveBundled || list[i].isBundled === true) }
        registry.availablePacks = list
        refreshActiveAvatar()
        return
      }
    }
    list.push({ manifest: manifest, isBundled: effectiveBundled })
    registry.availablePacks = list
    refreshActiveAvatar()
  }

  function applyReconciledUserPacks(userPacks) {
    var nextList = []
    var seenIds = {}
    var nextDiskIds = {}
    var hasBundledDefault = Boolean(
      registry._bundledStarterPack &&
      registry._bundledStarterPack.manifest &&
      registry._bundledStarterPack.manifest.id === Helpers.DEFAULT_FALLBACK_AVATAR_ID
    )
    for (var i = 0; i < userPacks.length; i++) {
      var uPack = userPacks[i]
      if (!uPack || !uPack.manifest || !uPack.manifest.id) continue
      var id = uPack.manifest.id
      if (hasBundledDefault && Helpers.isLegacyDefaultAvatarId(id)) {
        continue
      }
      if (seenIds[id]) continue
      seenIds[id] = true
      var isBundledId = Helpers.isBundledDefaultAvatarId(id)
      if (!isBundledId) {
        nextDiskIds[id] = true
      }
      nextList.push({ manifest: uPack.manifest, isBundled: isBundledId })
    }
    if (registry._bundledStarterPack && registry._bundledStarterPack.manifest) {
      var starterId = registry._bundledStarterPack.manifest.id
      if (!seenIds[starterId]) {
        seenIds[starterId] = true
        nextList.push(registry._bundledStarterPack)
      }
    }
    for (var j = 0; j < registry.availablePacks.length; j++) {
      var existing = registry.availablePacks[j]
      if (!existing || !existing.manifest || !existing.manifest.id) continue
      var existingId = existing.manifest.id
      if (hasBundledDefault && Helpers.isLegacyDefaultAvatarId(existingId)) {
        continue
      }
      if (seenIds[existingId]) continue
      if (existing.isBundled === true || !registry._knownDiskUserPackIds[existingId]) {
        seenIds[existingId] = true
        nextList.push(existing)
      }
    }
    var selectedRemovedFromDisk = Boolean(
      registry.selectedAvatarId !== Helpers.DEFAULT_FALLBACK_AVATAR_ID &&
      registry._knownDiskUserPackIds[registry.selectedAvatarId] === true &&
      !nextDiskIds[registry.selectedAvatarId]
    )
    registry._knownDiskUserPackIds = nextDiskIds
    registry.availablePacks = nextList
    if (selectedRemovedFromDisk) {
      registry.selectedAvatarId = Helpers.DEFAULT_FALLBACK_AVATAR_ID
    }
    registry.refreshActiveAvatar()
  }

  function reconcileUserPacks() {
    if (registry._scanInFlight) {
      registry._scanQueued = true
      return
    }
    registry._scanInFlight = true
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', registry)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = [
      "bash", "-c",
      "mkdir -m 700 -p \"$0\" 2>/dev/null; for d in \"$0\"/*/; do [[ -f \"$d/avatar.json\" ]] && printf '%s\\n' \"${d%/}\"; done; true",
      registry.userAvatarsDir
    ]
    proc.onExited.connect(function() {
      var text = collector.text ? String(collector.text).trim() : ""
      proc.destroy()
      var dirs = text !== "" ? text.split("\n") : []
      var validDirs = []
      for (var i = 0; i < dirs.length; i++) {
        var trimmed = String(dirs[i] || "").trim()
        if (trimmed !== "") validDirs.push(trimmed)
      }
      if (validDirs.length === 0) {
        registry.applyReconciledUserPacks([])
        registry._scanInFlight = false
        if (registry._scanQueued) {
          registry._scanQueued = false
          registry.reconcileUserPacks()
        }
        return
      }
      var remaining = validDirs.length
      var collected = []
      for (var j = 0; j < validDirs.length; j++) {
        (function(dirPath) {
          registry.loadManifestFromDir(dirPath, false, function(validated) {
            if (validated) {
              collected.push({ manifest: validated, isBundled: false })
            }
            remaining -= 1
            if (remaining <= 0) {
              registry.applyReconciledUserPacks(collected)
              registry._scanInFlight = false
              if (registry._scanQueued) {
                registry._scanQueued = false
                registry.reconcileUserPacks()
              }
            }
          })
        })(validDirs[j])
      }
    })
    proc.running = true
  }

  function checkUserPacksHotReload(forceRescan) {
    if (registry._probeInFlight) {
      registry._probeQueued = true
      if (forceRescan === true) {
        registry._probeForceQueued = true
      }
      return
    }
    registry._probeInFlight = true
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', registry)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    // Sub-second mtime (%y) + size (%s) across pack files and nested sprite/sound subdirectories
    var script = 'DIR="$1"; mkdir -m 700 -p "$DIR" 2>/dev/null; ' +
      'find "$DIR" -mindepth 2 -maxdepth 4 -type f ' +
      '\\( -name "avatar.json" -o -name "*.png" -o -name "*.webp" -o -name "*.ogg" -o -name "*.wav" \\) ' +
      '-exec stat -c "%n:%y:%s" {} + 2>/dev/null | LC_ALL=C sort'
    proc.command = ["bash", "-c", script, "avatar-sig", registry.userAvatarsDir]
    proc.onExited.connect(function() {
      var sig = collector.text ? String(collector.text).trim() : ""
      proc.destroy()
      registry._probeInFlight = false
      if (forceRescan === true || sig !== registry._lastUserAvatarsSignature) {
        registry._lastUserAvatarsSignature = sig
        registry._avatarReloadSeq += 1
        registry.reconcileUserPacks()
      }
      if (registry._probeQueued) {
        var nextForce = registry._probeForceQueued
        registry._probeQueued = false
        registry._probeForceQueued = false
        registry.checkUserPacksHotReload(nextForce)
      }
    })
    proc.running = true
  }

  function scanUserPacks() {
    loadBundledStarter()
    if (registry.userAvatarsDir && !_dirWatcher.running) {
      _dirWatcher.running = true
    }
    checkUserPacksHotReload(true)
  }
}
