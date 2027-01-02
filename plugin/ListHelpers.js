// Shared QVariantList-safe list detection and normalization helpers for plugin QML/JS modules.
// Qt6 QML list/sequence values (QVariantList, QStringList, QList<T>) fail raw Array.isArray() checks.
.pragma library

function isList(value) {
  if (!value || typeof value !== "object") return false;
  if (Array.isArray(value)) return true;
  return (
    typeof value.length === "number" &&
    isFinite(value.length) &&
    value.length >= 0 &&
    Math.floor(value.length) === value.length
  );
}

function toList(value) {
  if (!value || typeof value !== "object") return [];
  if (Array.isArray(value)) return value;
  if (
    typeof value.length === "number" &&
    isFinite(value.length) &&
    value.length >= 0 &&
    Math.floor(value.length) === value.length
  ) {
    var out = [];
    for (var i = 0; i < value.length; i++) {
      out.push(value[i]);
    }
    return out;
  }
  return [];
}
