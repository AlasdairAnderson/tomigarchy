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

  function hydrateStarterFallback(raw, dirPath) {
    if (!raw || typeof raw !== "object" || !raw.id || !raw.spriteSheet || !raw.animations) {
      return null
    }
    var base = String(dirPath || "").replace(/\/$/, "")
    var out = {}
    var keys = Object.keys(raw)
    for (var i = 0; i < keys.length; i++) out[keys[i]] = raw[keys[i]]
    if (base !== "" && String(out.spriteSheet).indexOf("/") !== 0 && String(out.spriteSheet).indexOf("file://") !== 0) {
      out.spriteSheet = base + "/" + out.spriteSheet
    }
    if (out.sounds && typeof out.sounds === "object") {
      var resolvedSounds = {}
      var sKeys = Object.keys(out.sounds)
      for (var s = 0; s < sKeys.length; s++) {
        var sp = String(out.sounds[sKeys[s]] || "")
        resolvedSounds[sKeys[s]] = (base !== "" && sp.indexOf("/") !== 0) ? (base + "/" + sp) : sp
      }
      out.sounds = resolvedSounds
    }
    out._reloadToken = registry._avatarReloadSeq
    return out
  }

  function hydrateCliPack(entry) {
    if (!entry || !entry.manifest || !entry.manifest.id) return null
    var m = entry.manifest
    var hydrated = {}
    var keys = Object.keys(m)
    for (var i = 0; i < keys.length; i++) hydrated[keys[i]] = m[keys[i]]
    if (typeof entry.absoluteSpriteSheetPath === "string" && entry.absoluteSpriteSheetPath !== "") {
      hydrated.spriteSheet = entry.absoluteSpriteSheetPath
    }
    if (entry.absoluteSoundPaths && typeof entry.absoluteSoundPaths === "object") {
      hydrated.sounds = entry.absoluteSoundPaths
    }
    hydrated._reloadToken = registry._avatarReloadSeq
    return {
      manifest: hydrated,
      isBundled: Boolean(entry.isBundled === true || Helpers.isBundledDefaultAvatarId(hydrated.id))
    }
  }

  // Fallback-only loader used when the tomigarchy CLI binary is absent from PATH.
  function loadBundledStarter() {
    if (!registry.pluginSourceDir) return
    var starterDir = registry.pluginSourceDir + "/avatars/starter"
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', registry)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["cat", starterDir + "/avatar.json"]
    proc.onExited.connect(function(code) {
      var rawText = (code === 0 && collector.text) ? String(collector.text) : ""
      proc.destroy()
      if (!rawText) return
      var hydrated = registry.hydrateStarterFallback(Helpers.safeJsonParse(rawText, null), starterDir)
      if (hydrated) {
        registry._bundledStarterPack = { manifest: hydrated, isBundled: true }
        registry.addPack(hydrated, true)
      }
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
    if (typeof registry.runCliJsonFn !== "function") {
      registry.applyReconciledUserPacks([])
      return
    }
    registry._scanInFlight = true
    registry.runCliJsonFn("list-avatars", ["avatars"], function(code, parsed) {
      var collected = []
      if (code === 0 && Array.isArray(parsed)) {
        for (var i = 0; i < parsed.length; i++) {
          var hydrated = registry.hydrateCliPack(parsed[i])
          if (hydrated) {
            if (hydrated.isBundled && Helpers.isBundledDefaultAvatarId(hydrated.manifest.id)) {
              registry._bundledStarterPack = hydrated
            }
            collected.push(hydrated)
          }
        }
      }
      registry.applyReconciledUserPacks(collected)
      registry._scanInFlight = false
      if (registry._scanQueued) {
        registry._scanQueued = false
        registry.reconcileUserPacks()
      }
    })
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
