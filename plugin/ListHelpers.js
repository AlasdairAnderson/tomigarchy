// Shared QVariantList-safe list detection and normalization helpers for plugin QML/JS modules.
// Qt6 QML list/sequence values (QVariantList, QStringList, QList<T>) fail raw Array.isArray() checks.
.pragma library

function isList(value) {
  if (!value || typeof value !== "object") return false;
  if (Array.isArray(value)) return true;
  var len = value.length;
  if (typeof len !== "number" || !isFinite(len) || len < 0 || Math.floor(len) !== len) {
    return false;
  }
  return len === 0 || (0 in value) || value[0] !== undefined;
}

function toList(value) {
  if (Array.isArray(value)) return value;
  if (!isList(value)) return [];
  var out = [];
  for (var i = 0; i < value.length; i++) {
    out.push(value[i]);
  }
  return out;
}
