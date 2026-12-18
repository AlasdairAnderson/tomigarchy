"""Local workspace registry. Only the registry is ever written."""
import fcntl
import json
import os
from pathlib import Path
import sys
import tempfile
import unicodedata
import uuid
from urllib.parse import unquote, urlsplit


def normalize_favourite_models(raw):
    if raw is None:
        return None
    if not isinstance(raw, list):
        raise ValueError("Invalid favourite models override.")
    seen = set()
    out = []
    for item in raw:
        if not isinstance(item, dict):
            continue
        inst = str(item.get("instanceId") or "").strip()
        model = str(item.get("model") or "").strip()
        if not inst or not model:
            continue
        key = (inst, model)
        if key in seen:
            continue
        seen.add(key)
        out.append({"instanceId": inst, "model": model})
    return out


def normalize_thinking_override(raw):
    if raw is None:
        return ""
    if not isinstance(raw, str):
        raise ValueError("Invalid thinking level override.")
    return raw.strip()


def describe(entry):
    folder = Path(entry["path"])
    favicon = ""
    for directory in ("", "public", "static", "src/app", "app"):
        for extension in ("png", "ico", "svg"):
            candidate = folder / directory / ("favicon." + extension)
            if candidate.is_file() and candidate.resolve().is_relative_to(folder.resolve()):
                favicon = candidate.as_uri()
                break
        if favicon:
            break
    raw_favs = entry.get("favouriteModelsOverride")
    favs = normalize_favourite_models(raw_favs) if isinstance(raw_favs, list) else None
    raw_thinking = entry.get("thinkingLevelOverride")
    thinking = raw_thinking.strip() if isinstance(raw_thinking, str) else ""
    return dict(
        entry,
        available=folder.is_dir(),
        favicon=favicon,
        favouriteModelsOverride=favs,
        thinkingLevelOverride=thinking,
    )


def apply_favourite_models_override(entry, raw):
    favs = normalize_favourite_models(raw)
    if favs is None:
        entry.pop("favouriteModelsOverride", None)
    else:
        entry["favouriteModelsOverride"] = favs


def update(action, data, entries):
    if action == "list":
        return None
    if action in ("save", "remove", "set-favourites"):
        entry = next((e for e in entries if e["id"] == data["id"]), None)
        if not entry:
            raise ValueError("Workspace no longer exists.")
        if action == "remove":
            entries.remove(entry)
            return None
        if action == "set-favourites":
            apply_favourite_models_override(entry, data.get("favouriteModelsOverride"))
            return entry
    folder = Path(data["path"])
    # Match ECMAScript trim() in QML and the CLI, including the byte order mark.
    last = str(folder)[-1]
    if last in "\t\n\v\f\r\ufeff" or unicodedata.category(last).startswith("Z"):
        raise ValueError("Choose a folder whose path does not end in whitespace.")
    if not folder.is_absolute() or not folder.is_dir():
        raise ValueError("Choose an existing local folder.")
    existing = next((e for e in entries if e["path"] == str(folder)), None)
    if action == "preview":
        return dict(path=str(folder))
    if action == "save":
        if existing and existing != entry:
            raise ValueError("This folder already belongs to another workspace.")
        name = data["name"].strip()
        if not name:
            raise ValueError("Enter a display name.")
        icon_file = data.get("iconFile", "") if not data["icon"] else ""
        if icon_file:
            url = urlsplit(icon_file)
            image = Path(unquote(url.path))
            if url.scheme != "file" or url.netloc or not image.is_absolute():
                raise ValueError("Choose a local image.")
            if icon_file != entry.get("iconFile") and not image.is_file():
                raise ValueError("Choose an existing image.")
            entry["iconFile"] = image.as_uri()
        else:
            entry.pop("iconFile", None)
        if "favouriteModelsOverride" in data:
            apply_favourite_models_override(entry, data.get("favouriteModelsOverride"))
        if "thinkingLevelOverride" in data:
            thinking = normalize_thinking_override(data.get("thinkingLevelOverride"))
            if thinking:
                entry["thinkingLevelOverride"] = thinking
            else:
                entry.pop("thinkingLevelOverride", None)
        entry.update(name=name, path=str(folder), icon=data["icon"], colour=data["colour"])
        return entry
    if action != "add":
        raise ValueError("Unknown workspace action.")
    custom_name = str(data.get("name") or "").strip()
    if existing:
        if custom_name:
            existing["name"] = custom_name
        return existing
    entry = dict(id=uuid.uuid4().hex, path=str(folder), name=custom_name or folder.name or "/",
                 icon="", colour="accent")
    entries.append(entry)
    return entry


def main(action, data):
    override_dir = os.getenv("TOMIGARCHY_WORKSPACES_DIR")
    config = Path(override_dir) if override_dir else Path(os.getenv("XDG_CONFIG_HOME") or Path.home() / ".config") / "tomigarchy"
    config.mkdir(parents=True, exist_ok=True)
    registry = config / "workspaces.json"
    with (config / "workspaces.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        entries = json.loads(registry.read_text()) if registry.exists() else []
        if not isinstance(entries, list) or not all(isinstance(e, dict) for e in entries):
            raise ValueError("Invalid workspace registry.")
        before = [entry.copy() for entry in entries]
        selected = update(action, data, entries)
        if entries != before:
            with tempfile.NamedTemporaryFile(mode="w", dir=config, delete=False) as tmp:
                json.dump(entries, tmp)
            os.replace(tmp.name, registry)
    result = dict(entries=[describe(e) for e in entries],
                  selected=describe(selected) if selected else None)
    check_path = data.get("checkPath") if isinstance(data, dict) else None
    if isinstance(check_path, str) and check_path.strip():
        raw_path = check_path.strip()
        candidate = Path(raw_path)
        result["checkPath"] = raw_path
        result["checkPathAvailable"] = candidate.is_absolute() and candidate.is_dir()
    return result


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1], json.loads(sys.argv[2]))))
    except (ValueError, OSError, KeyError, TypeError) as error:
        print(json.dumps(dict(error=str(error))))
