#!/usr/bin/env python3
"""Configure Claude Code, Codex CLI, and OpenCode for NormaHub."""

from __future__ import annotations

import datetime as _dt
import json
import os
import re
import sys
import tempfile
from pathlib import Path
from typing import Any

ANTHROPIC_BASE_URL = "https://api.normahub.cc"
OPENAI_BASE_URL = "https://api.normahub.cc/v1"

CLAUDE_ENV_KEYS = (
    "ANTHROPIC_BASE_URL",
    "ANTHROPIC_AUTH_TOKEN",
    "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY",
    "CLAUDE_CODE_DISABLE_1M_CONTEXT",
    "ANTHROPIC_DEFAULT_OPUS_MODEL",
    "ANTHROPIC_DEFAULT_SONNET_MODEL",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL",
    "ANTHROPIC_DEFAULT_FABLE_MODEL",
)

CODEX_ROOT_BEGIN = "# BEGIN NORMAHUB CODEX ROOT"
CODEX_ROOT_END = "# END NORMAHUB CODEX ROOT"
CODEX_PROVIDER_BEGIN = "# BEGIN NORMAHUB CODEX PROVIDER"
CODEX_PROVIDER_END = "# END NORMAHUB CODEX PROVIDER"
CODEX_ROOT_KEYS = {"model", "model_provider", "model_catalog_json"}


class ConfigError(Exception):
    """Controlled configuration failure reported cleanly without tracebacks."""


def eprint(message: str) -> None:
    print(message, file=sys.stderr)


def read_key_from_env() -> str:
    key_file = os.environ.get("NH_KEY_FILE", "").strip()
    if key_file:
        path = Path(key_file)
        try:
            key = path.read_text(encoding="utf-8")
        except OSError as exc:
            raise ConfigError(f"Error: cannot read temporary key file: {exc}") from exc
        finally:
            try:
                path.unlink()
            except OSError:
                pass
        return key.rstrip("\r\n")
    return os.environ.get("NORMAHUB_KEY", "").rstrip("\r\n")


def load_catalog_items(catalog_path: str) -> list[dict[str, Any]]:
    try:
        raw = Path(catalog_path).read_text(encoding="utf-8")
    except OSError as exc:
        raise ConfigError(f"Error: unreadable model catalog {catalog_path}: {exc}") from exc

    stripped = raw.lstrip()
    if stripped.startswith("<"):
        raise ConfigError(
            "Error: NormaHub returned HTML instead of JSON (check proxy or captive portal)."
        )
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ConfigError(f"Error: NormaHub returned an invalid JSON model catalog: {exc}") from exc

    if not isinstance(payload, dict):
        raise ConfigError("Error: NormaHub model catalog root must be a JSON object.")

    items = payload.get("models")
    if not isinstance(items, list):
        items = payload.get("data")
    if not isinstance(items, list) or not items:
        raise ConfigError("Error: NormaHub returned an empty or invalid model catalog.")
    return [item for item in items if isinstance(item, dict)]


def _positive_price(value: Any) -> bool:
    if value is None or isinstance(value, bool):
        return False
    try:
        return float(value) > 0.0
    except (TypeError, ValueError):
        return False


def is_media_model(model_id: str, item: dict[str, Any]) -> bool:
    slug = model_id.strip().lower()
    if "image" in slug or "video" in slug:
        return True
    endpoints = item.get("endpoints")
    if isinstance(endpoints, list):
        for ep in endpoints:
            if not isinstance(ep, str):
                continue
            low = ep.lower()
            if "/images" in low or "/video" in low:
                return True
    pricing = item.get("pricing")
    if isinstance(pricing, dict):
        for price_key in (
            "image_price",
            "video_price_480p_per_sec",
            "video_price_720p_per_sec",
            "video_price_1080p_per_sec",
            "video_price_4k_per_sec",
        ):
            if _positive_price(pricing.get(price_key)):
                return True
    return False


def is_claude_model(model_id: str) -> bool:
    slug = model_id.strip().lower()
    return slug.startswith("claude") or "claude" in slug.split("-")


def model_endpoints(item: dict[str, Any]) -> list[str]:
    eps = item.get("endpoints")
    if not isinstance(eps, list):
        return []
    return [ep.strip().lower() for ep in eps if isinstance(ep, str) and ep.strip()]


def model_supports_messages(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    return not eps or "/v1/messages" in eps


def model_supports_responses(item: dict[str, Any]) -> bool:
    eps = model_endpoints(item)
    return not eps or "/v1/responses" in eps


def model_supports_vision(item: dict[str, Any]) -> bool:
    caps = item.get("capabilities")
    return isinstance(caps, dict) and caps.get("vision") is True


def _version_tuple(model_id: str) -> tuple[int, ...]:
    nums = [int(part) for part in re.findall(r"\d+", model_id)]
    return tuple(nums)


def _rank_key(item: dict[str, Any], family_prefixes: tuple[str, ...]) -> tuple[Any, ...]:
    model_id = str(item.get("id", "")).strip()
    slug = model_id.lower()
    fam_score = 0
    for idx, prefix in enumerate(family_prefixes):
        if slug.startswith(prefix):
            fam_score = len(family_prefixes) - idx
            break
    pricing = item.get("pricing")
    featured = 1 if isinstance(pricing, dict) and pricing.get("is_featured") is True else 0
    ver = _version_tuple(slug)
    # Pad version numbers to fixed length 4 so (6, 2) > (6, 1) > (6, 0) cleanly.
    padded_ver = (ver + (0, 0, 0, 0))[:4]
    return (fam_score, padded_ver, featured, slug)


def pick_best_model(
    items: list[dict[str, Any]],
    family_prefixes: tuple[str, ...],
) -> str | None:
    candidates = [
        item
        for item in items
        if any(str(item.get("id", "")).strip().lower().startswith(p) for p in family_prefixes)
    ]
    if not candidates:
        return None
    best = max(candidates, key=lambda it: _rank_key(it, family_prefixes))
    return str(best["id"]).strip()


def resolve_target(path: Path) -> Path:
    """Resolve symlinks cleanly so dotfile managers (Stow/Chezmoi) are preserved."""
    if path.is_symlink():
        return Path(os.path.realpath(path))
    return path


def write_atomic(path: Path, text: str, mode: int = 0o600) -> None:
    target = resolve_target(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        prefix=".normahub-", suffix=".tmp", dir=str(target.parent)
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_name, mode)
        os.replace(tmp_name, target)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def write_with_backup(
    path: Path,
    text: str,
    backup_dir: Path,
    backup_tag: str,
    mode: int = 0o600,
) -> bool:
    """Write atomically; create a timestamped 0600 backup if existing bytes changed."""
    target = resolve_target(path)
    if target.exists():
        try:
            existing = target.read_text(encoding="utf-8")
        except OSError as exc:
            raise ConfigError(f"Error: cannot read {path}: {exc}") from exc
        if existing == text:
            return False
        backup_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(backup_dir, 0o700)
        ts = _dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        bak_path = backup_dir / f"{backup_tag}.{ts}.bak"
        write_atomic(bak_path, existing, mode=0o600)
    write_atomic(path, text, mode=mode)
    return True


def restore_latest_backup(backup_dir: Path, mapping: dict[str, Path]) -> list[str]:
    restored: list[str] = []
    if not backup_dir.is_dir():
        return restored
    for tag, dest in mapping.items():
        candidates = sorted(backup_dir.glob(f"{tag}.*.bak"))
        if not candidates:
            continue
        latest = candidates[-1]
        content = latest.read_text(encoding="utf-8")
        write_atomic(dest, content, mode=0o600)
        restored.append(f"{dest} <- {latest.name}")
    return restored


def strip_jsonc(raw: str) -> str:
    """Remove // comments, /* ... */ blocks, and trailing commas outside JSON strings."""
    out: list[str] = []
    i = 0
    n = len(raw)
    in_string = False
    while i < n:
        ch = raw[i]
        if in_string:
            out.append(ch)
            if ch == "\\":
                if i + 1 < n:
                    out.append(raw[i + 1])
                    i += 2
                    continue
            elif ch == '"':
                in_string = False
            i += 1
            continue

        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and raw[i + 1] == "/":
            i += 2
            while i < n and raw[i] not in ("\n", "\r"):
                i += 1
        elif ch == "/" and i + 1 < n and raw[i + 1] == "*":
            i += 2
            while i + 1 < n and not (raw[i] == "*" and raw[i + 1] == "/"):
                i += 1
            if i + 1 >= n:
                raise ConfigError("Error: unterminated /* comment in JSONC config.")
            i += 2
        else:
            out.append(ch)
            i += 1

    without_comments = "".join(out)
    # Remove trailing commas before } or ] outside strings.
    cleaned: list[str] = []
    i = 0
    m = len(without_comments)
    in_string = False
    while i < m:
        ch = without_comments[i]
        if in_string:
            cleaned.append(ch)
            if ch == "\\" and i + 1 < m:
                cleaned.append(without_comments[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            cleaned.append(ch)
            i += 1
            continue
        if ch == ",":
            j = i + 1
            while j < m and without_comments[j] in " \t\r\n":
                j += 1
            if j < m and without_comments[j] in ("}", "]"):
                i += 1
                continue
        cleaned.append(ch)
        i += 1
    return "".join(cleaned)


def load_json_object(path: Path, allow_jsonc: bool = False) -> dict[str, Any]:
    target = resolve_target(path)
    if not target.exists():
        return {}
    try:
        raw = target.read_text(encoding="utf-8")
    except OSError as exc:
        raise ConfigError(f"Error: cannot read {path}: {exc}") from exc
    if not raw.strip():
        return {}
    try:
        parsed_raw = strip_jsonc(raw) if allow_jsonc else raw
        data = json.loads(parsed_raw)
    except json.JSONDecodeError as exc:
        raise ConfigError(f"Error: refusing to overwrite invalid {path.name}: {exc}") from exc
    if not isinstance(data, dict):
        raise ConfigError(f"Error: {path.name} must contain a JSON object.")
    return data


# --- TOML line-scanner, marker cleaner, and fallback validator ---------------


def _scan_multiline_delimiter(line: str, active_delim: str | None) -> str | None:
    """Track triple-quoted multiline strings (\"\"\" or ''') across TOML lines."""
    i = 0
    n = len(line)
    in_single: str | None = None
    while i < n:
        if active_delim is not None:
            if line[i : i + 3] == active_delim:
                if active_delim == '"""':
                    # Count preceding backslashes to detect escaped quotes.
                    bs = 0
                    j = i - 1
                    while j >= 0 and line[j] == "\\":
                        bs += 1
                        j -= 1
                    if bs % 2 == 1:
                        i += 1
                        continue
                active_delim = None
                i += 3
                continue
            if active_delim == '"""' and line[i] == "\\":
                i += 2
                continue
            i += 1
            continue

        ch = line[i]
        if in_single is not None:
            if ch == "\\" and in_single == '"':
                i += 2
                continue
            if ch == in_single:
                in_single = None
            i += 1
            continue

        if ch == "#":
            break
        if line[i : i + 3] in ('"""', "'''"):
            active_delim = line[i : i + 3]
            i += 3
            continue
        if ch in ('"', "'"):
            in_single = ch
        i += 1
    return active_delim


def _strip_toml_comment(line: str) -> str:
    in_quote: str | None = None
    i = 0
    while i < len(line):
        ch = line[i]
        if in_quote:
            if ch == "\\" and in_quote == '"':
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "'"):
                in_quote = ch
            elif ch == "#":
                return line[:i]
        i += 1
    return line


def _parse_table_header(stripped_no_comment: str) -> str | None:
    if not (stripped_no_comment.startswith("[") and stripped_no_comment.endswith("]")):
        return None
    inner = stripped_no_comment[1:-1].strip()
    if inner.startswith("[") and inner.endswith("]"):
        inner = inner[1:-1].strip()
    parts = [p.strip().strip('"').strip("'") for p in inner.split(".")]
    return ".".join(p for p in parts if p)


def _strip_normahub_codex_toml(text: str) -> str:
    """Safely strip NormaHub markers, root keys, and normahub provider subtables."""
    lines = text.splitlines(keepends=True)
    kept: list[str] = []
    active_delim: str | None = None
    in_marker_block: str | None = None
    skip_normahub_table = False
    seen_first_table = False

    for line in lines:
        if active_delim is not None:
            if not (in_marker_block or skip_normahub_table):
                kept.append(line)
            active_delim = _scan_multiline_delimiter(line, active_delim)
            continue

        stripped = line.strip()
        if in_marker_block is not None:
            if stripped == in_marker_block:
                in_marker_block = None
            continue

        if stripped == CODEX_ROOT_BEGIN:
            in_marker_block = CODEX_ROOT_END
            continue
        if stripped == CODEX_PROVIDER_BEGIN:
            in_marker_block = CODEX_PROVIDER_END
            continue

        no_comment = _strip_toml_comment(line).strip()
        table_name = _parse_table_header(no_comment)
        if table_name is not None:
            seen_first_table = True
            if table_name == "model_providers.normahub" or table_name.startswith(
                "model_providers.normahub."
            ):
                skip_normahub_table = True
                continue
            skip_normahub_table = False
            kept.append(line)
            continue

        if skip_normahub_table:
            active_delim = _scan_multiline_delimiter(line, None)
            continue

        if not seen_first_table and "=" in no_comment:
            key_part = no_comment.split("=", 1)[0].strip().strip('"').strip("'")
            if key_part in CODEX_ROOT_KEYS:
                active_delim = _scan_multiline_delimiter(line, None)
                continue

        kept.append(line)
        active_delim = _scan_multiline_delimiter(line, None)

    return "".join(kept)


def _bracket_delta_outside_strings(line: str) -> tuple[int, bool]:
    """Return net [ - ] balance and unclosed single-line string flag outside TOML comments."""
    in_q: str | None = None
    delta = 0
    i = 0
    while i < len(line):
        ch = line[i]
        if in_q is not None:
            if ch == "\\" and in_q == '"':
                i += 2
                continue
            if ch == in_q:
                in_q = None
        else:
            if ch == "#":
                break
            if ch in ('"', "'"):
                in_q = ch
            elif ch == "[":
                delta += 1
            elif ch == "]":
                delta -= 1
        i += 1
    return delta, in_q is not None


def validate_toml_basic(text: str) -> None:
    """Pure-Python structural TOML fallback validator for Python < 3.11."""
    active_delim: str | None = None
    bracket_depth = 0
    seen_keys: dict[str, set[str]] = {"": set()}
    current_table = ""

    for lineno, line in enumerate(text.splitlines(), start=1):
        if active_delim is not None:
            active_delim = _scan_multiline_delimiter(line, active_delim)
            continue

        if bracket_depth > 0:
            active_delim = _scan_multiline_delimiter(line, None)
            if active_delim is None:
                delta, unclosed = _bracket_delta_outside_strings(line)
                if unclosed:
                    raise ConfigError(f"Error: unterminated string in config.toml line {lineno}")
                bracket_depth += delta
            if bracket_depth < 0:
                raise ConfigError(f"Error: unmatched ']' in config.toml line {lineno}")
            continue

        no_c = _strip_toml_comment(line).strip()
        if not no_c:
            continue

        if no_c.startswith("["):
            if not no_c.endswith("]"):
                raise ConfigError(f"Error: invalid TOML table header at line {lineno}: {no_c}")
            table_name = _parse_table_header(no_c)
            if not table_name:
                raise ConfigError(f"Error: empty TOML table name at line {lineno}")
            current_table = table_name
            seen_keys.setdefault(current_table, set())
            continue

        if "=" not in no_c:
            raise ConfigError(f"Error: invalid TOML syntax at line {lineno}: {no_c}")

        key_raw, val_raw = no_c.split("=", 1)
        key = key_raw.strip()
        val = val_raw.strip()
        if not key:
            raise ConfigError(f"Error: empty key in config.toml line {lineno}")
        if key in seen_keys[current_table]:
            raise ConfigError(
                f"Error: duplicate key '{key}' in table '[{current_table}]' at line {lineno}"
            )
        seen_keys[current_table].add(key)

        if not val:
            raise ConfigError(f"Error: missing value for '{key}' at line {lineno}")

        active_delim = _scan_multiline_delimiter(val, None)
        if active_delim is None:
            delta, unclosed = _bracket_delta_outside_strings(val)
            if unclosed:
                raise ConfigError(f"Error: unterminated string at line {lineno}")
            bracket_depth += delta
            if bracket_depth < 0:
                raise ConfigError(f"Error: unmatched ']' at line {lineno}")

    if active_delim is not None or bracket_depth != 0:
        raise ConfigError("Error: unterminated multiline string or array in config.toml.")


def validate_toml(text: str) -> None:
    try:
        import tomllib
    except ImportError:
        validate_toml_basic(text)
        return
    try:
        tomllib.loads(text)
    except tomllib.TOMLDecodeError as exc:
        raise ConfigError(f"Error: refusing to write invalid config.toml: {exc}") from exc


def toml_string(value: str) -> str:
    return json.dumps(str(value), ensure_ascii=False)


# --- Tool configurators ------------------------------------------------------


def _claude_paths() -> tuple[Path, Path, Path, Path, Path]:
    cfg_env = os.environ.get("CLAUDE_CONFIG_DIR", "").strip()
    claude_dir = Path(cfg_env) if cfg_env else Path.home() / ".claude"
    settings_file = claude_dir / "settings.json"
    catalog_file = claude_dir / "cache" / "gateway-models.json"
    claude_json = (Path(cfg_env) / ".claude.json") if cfg_env else (Path.home() / ".claude.json")
    backup_dir = claude_dir / ".normahub-backups"
    return claude_dir, settings_file, catalog_file, claude_json, backup_dir


def configure_claude(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
) -> None:
    claude_dir, settings_file, catalog_file, claude_json, backup_dir = _claude_paths()
    backup_map = {"settings.json": settings_file, "claude.json": claude_json}

    if action == "restore":
        restored = restore_latest_backup(backup_dir, backup_map)
        if not restored:
            raise ConfigError(f"Error: no Claude backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored Claude config: {entry}")
        return

    if action == "uninstall":
        if settings_file.exists():
            settings = load_json_object(settings_file)
            env = settings.get("env")
            if isinstance(env, dict):
                for key in CLAUDE_ENV_KEYS:
                    env.pop(key, None)
                if not env:
                    settings.pop("env", None)
            model_val = settings.get("model")
            if isinstance(model_val, str) and model_val.startswith("claude-"):
                settings.pop("model", None)
            write_with_backup(
                settings_file,
                json.dumps(settings, ensure_ascii=False, indent=2) + "\n",
                backup_dir,
                "settings.json",
            )
            print(f"Removed NormaHub Claude configuration from {settings_file}")
        if catalog_file.exists():
            catalog_file.unlink()
            print(f"Removed {catalog_file}")
        return

    models = []
    model_items: list[dict[str, Any]] = []
    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if not is_claude_model(model_id):
            continue
        if is_media_model(model_id, item):
            continue
        if not model_supports_messages(item):
            continue
        models.append(model_id)
        model_items.append({"id": model_id, **item})

    if not models:
        raise ConfigError("Error: NormaHub catalog contains no valid Claude /v1/messages models.")

    settings = load_json_object(settings_file)
    env = settings.get("env")
    if not isinstance(env, dict):
        env = {}
        settings["env"] = env

    if "ANTHROPIC_API_KEY" in env or os.environ.get("ANTHROPIC_API_KEY"):
        eprint(
            "[WARN] ANTHROPIC_API_KEY is set and may conflict with NormaHub ANTHROPIC_AUTH_TOKEN."
        )

    effective_key = api_key or str(env.get("ANTHROPIC_AUTH_TOKEN", "")).strip()
    if not effective_key:
        raise ConfigError(
            "Error: no existing Claude ANTHROPIC_AUTH_TOKEN found; run install with an API key."
        )

    env.pop("ANTHROPIC_DEFAULT_FABLE_MODEL", None)
    env["ANTHROPIC_BASE_URL"] = ANTHROPIC_BASE_URL
    env["ANTHROPIC_AUTH_TOKEN"] = effective_key
    env["CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY"] = "1"
    env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] = "1"

    best_opus = pick_best_model(model_items, ("claude-opus-",))
    best_sonnet = pick_best_model(model_items, ("claude-sonnet-",))
    best_haiku = pick_best_model(model_items, ("claude-haiku-", "claude-fable-", "claude-sonnet-"))

    if best_opus:
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = best_opus
    else:
        env.pop("ANTHROPIC_DEFAULT_OPUS_MODEL", None)
    if best_sonnet:
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = best_sonnet
    else:
        env.pop("ANTHROPIC_DEFAULT_SONNET_MODEL", None)
    if best_haiku:
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = best_haiku
    else:
        env.pop("ANTHROPIC_DEFAULT_HAIKU_MODEL", None)

    if requested_model:
        if requested_model not in models:
            raise ConfigError(
                f"Error: requested Claude model '{requested_model}' is not available. "
                f"Available: {', '.join(models)}"
            )
        default_model = requested_model
    else:
        default_model = best_sonnet or best_opus or models[0]
    settings["model"] = default_model

    claude_dir.mkdir(parents=True, exist_ok=True)
    catalog_file.parent.mkdir(parents=True, exist_ok=True)

    write_with_backup(
        settings_file,
        json.dumps(settings, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        "settings.json",
    )
    write_atomic(
        catalog_file,
        json.dumps({"data": [{"id": model} for model in models]}, ensure_ascii=False, indent=2)
        + "\n",
    )

    onboarding = load_json_object(claude_json)
    if onboarding.get("hasCompletedOnboarding") is not True:
        onboarding["hasCompletedOnboarding"] = True
        write_with_backup(
            claude_json,
            json.dumps(onboarding, ensure_ascii=False, indent=2) + "\n",
            backup_dir,
            "claude.json",
        )

    print(f"Configured {len(models)} NormaHub Claude model(s) in {settings_file}")
    print(f"Default model: {default_model}")


def _codex_paths() -> tuple[Path, Path, Path, Path]:
    codex_env = os.environ.get("CODEX_HOME", "").strip()
    codex_dir = Path(codex_env) if codex_env else Path.home() / ".codex"
    config_file = codex_dir / "config.toml"
    catalog_file = codex_dir / "normahub-models.json"
    backup_dir = codex_dir / ".normahub-backups"
    return codex_dir, config_file, catalog_file, backup_dir


def _extract_existing_codex_bearer(text: str) -> str:
    match = re.search(
        r'(?m)^\s*experimental_bearer_token\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"',
        text,
    )
    return match.group(1) if match else ""


def configure_codex(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
) -> None:
    codex_dir, config_file, catalog_file, backup_dir = _codex_paths()
    backup_map = {"config.toml": config_file}

    if action == "restore":
        restored = restore_latest_backup(backup_dir, backup_map)
        if not restored:
            raise ConfigError(f"Error: no Codex backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored Codex config: {entry}")
        return

    if action == "uninstall":
        if config_file.exists():
            raw_text = resolve_target(config_file).read_text(encoding="utf-8")
            cleaned = _strip_normahub_codex_toml(raw_text).strip()
            final_text = (cleaned + "\n") if cleaned else ""
            validate_toml(final_text)
            write_with_backup(config_file, final_text, backup_dir, "config.toml")
            print(f"Removed NormaHub Codex configuration from {config_file}")
        if catalog_file.exists():
            catalog_file.unlink()
            print(f"Removed {catalog_file}")
        return

    catalog: list[dict[str, Any]] = []
    valid_items: list[dict[str, Any]] = []
    priority = 0
    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if is_claude_model(model_id) or is_media_model(model_id, item):
            continue
        if not model_supports_responses(item):
            continue
        priority += 1
        context = item.get("context_window")
        context = context if isinstance(context, int) and not isinstance(context, bool) and context > 0 else None
        modalities = ["text", "image"] if model_supports_vision(item) else ["text"]
        catalog.append(
            {
                "slug": model_id,
                "display_name": model_id,
                "description": "Available through NormaHub",
                "default_reasoning_level": "medium",
                "supported_reasoning_levels": [
                    {"effort": "low", "description": "Faster responses"},
                    {"effort": "medium", "description": "Balanced reasoning"},
                    {"effort": "high", "description": "Deeper reasoning"},
                ],
                "shell_type": "unified_exec",
                "visibility": "list",
                "supported_in_api": True,
                "priority": priority,
                "availability_nux": None,
                "upgrade": None,
                "base_instructions": (
                    "You are Codex, a coding agent. Work with the user in the current "
                    "workspace to complete software engineering tasks."
                ),
                "support_verbosity": bool(
                    isinstance(item.get("capabilities"), dict)
                    and item["capabilities"].get("verbosity", True)
                ),
                "default_verbosity": None,
                "apply_patch_tool_type": "freeform",
                "truncation_policy": {"mode": "tokens", "limit": 10000},
                "supports_parallel_tool_calls": True,
                "context_window": context,
                "max_context_window": context,
                "experimental_supported_tools": [],
                "input_modalities": modalities,
            }
        )
        valid_items.append({"id": model_id, **item})

    if not catalog:
        raise ConfigError("Error: NormaHub catalog contains no valid Codex /v1/responses models.")

    available_ids = [entry["slug"] for entry in catalog]
    if requested_model:
        if requested_model not in available_ids:
            raise ConfigError(
                f"Error: requested Codex model '{requested_model}' is not available. "
                f"Available: {', '.join(available_ids)}"
            )
        default_model = requested_model
    else:
        default_model = pick_best_model(valid_items, ("gpt-",)) or available_ids[0]

    codex_dir.mkdir(parents=True, exist_ok=True)
    catalog_abs = resolve_target(catalog_file).resolve()
    write_atomic(
        catalog_file,
        json.dumps({"models": catalog}, ensure_ascii=False, indent=2) + "\n",
    )

    existing_text = ""
    if resolve_target(config_file).exists():
        existing_text = resolve_target(config_file).read_text(encoding="utf-8")
        validate_toml(existing_text)

    preserved_bearer = _extract_existing_codex_bearer(existing_text)
    stripped = _strip_normahub_codex_toml(existing_text).strip()

    use_inline = inline_key or (action == "sync-models" and bool(preserved_bearer) and not api_key)
    auth_line = (
        f"experimental_bearer_token = {toml_string(api_key or preserved_bearer)}"
        if use_inline and (api_key or preserved_bearer)
        else 'env_key = "NORMAHUB_API_KEY"'
    )

    root_block = (
        f"{CODEX_ROOT_BEGIN}\n"
        f"model = {toml_string(default_model)}\n"
        'model_provider = "normahub"\n'
        f"model_catalog_json = {toml_string(str(catalog_abs))}\n"
        f"{CODEX_ROOT_END}\n"
    )
    provider_block = (
        f"{CODEX_PROVIDER_BEGIN}\n"
        "[model_providers.normahub]\n"
        'name = "NormaHub"\n'
        f"base_url = {toml_string(OPENAI_BASE_URL)}\n"
        'wire_api = "responses"\n'
        f"{auth_line}\n"
        f"{CODEX_PROVIDER_END}\n"
    )

    if stripped:
        result = f"{root_block}\n{stripped}\n\n{provider_block}"
    else:
        result = f"{root_block}\n{provider_block}"

    validate_toml(result)
    write_with_backup(config_file, result, backup_dir, "config.toml")
    print(f"Configured {len(catalog)} NormaHub Codex model(s) in {config_file}")
    print(f"Default model: {default_model}")
    if not use_inline:
        print("Codex auth uses env var: export NORMAHUB_API_KEY=\"<your-key>\"")


def _opencode_paths() -> tuple[Path, Path, Path]:
    oc_env = os.environ.get("OPENCODE_CONFIG_DIR", "").strip()
    if oc_env:
        oc_dir = Path(oc_env)
    else:
        xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
        base = Path(xdg) if xdg else Path.home() / ".config"
        oc_dir = base / "opencode"

    json_path = oc_dir / "opencode.json"
    jsonc_path = oc_dir / "opencode.jsonc"
    config_file = jsonc_path if (jsonc_path.exists() and not json_path.exists()) else json_path
    backup_dir = oc_dir / ".normahub-backups"
    return oc_dir, config_file, backup_dir


def configure_opencode(
    action: str,
    api_key: str,
    items: list[dict[str, Any]],
    requested_model: str,
    inline_key: bool,
) -> None:
    oc_dir, config_file, backup_dir = _opencode_paths()
    backup_map = {config_file.name: config_file}

    if action == "restore":
        restored = restore_latest_backup(backup_dir, backup_map)
        if not restored:
            raise ConfigError(f"Error: no OpenCode backups found in {backup_dir}")
        for entry in restored:
            print(f"Restored OpenCode config: {entry}")
        return

    if action == "uninstall":
        if resolve_target(config_file).exists():
            config = load_json_object(config_file, allow_jsonc=True)
            providers = config.get("provider")
            if isinstance(providers, dict):
                providers.pop("normahub", None)
                providers.pop("normahub-anthropic", None)
                if not providers:
                    config.pop("provider", None)
            model_val = config.get("model")
            if isinstance(model_val, str) and (
                model_val.startswith("normahub/") or model_val.startswith("normahub-anthropic/")
            ):
                config.pop("model", None)
            write_with_backup(
                config_file,
                json.dumps(config, ensure_ascii=False, indent=2) + "\n",
                backup_dir,
                config_file.name,
            )
            print(f"Removed NormaHub OpenCode configuration from {config_file}")
        return

    openai_models: dict[str, dict[str, Any]] = {}
    anthropic_models: dict[str, dict[str, Any]] = {}
    openai_items: list[dict[str, Any]] = []
    anthropic_items: list[dict[str, Any]] = []

    for item in items:
        model_id = item.get("id")
        if not isinstance(model_id, str) or not model_id.strip():
            continue
        model_id = model_id.strip()
        if is_media_model(model_id, item):
            continue

        context = item.get("context_window")
        context = context if isinstance(context, int) and not isinstance(context, bool) and context > 0 else 128000
        limits = item.get("limits") if isinstance(item.get("limits"), dict) else {}
        output = item.get("max_output_tokens")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = item.get("output_tokens")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = limits.get("output")
        if not isinstance(output, int) or isinstance(output, bool) or output <= 0:
            output = 65536

        modalities_in = ["text", "image"] if model_supports_vision(item) else ["text"]
        entry = {
            "name": model_id,
            "modalities": {"input": modalities_in, "output": ["text"]},
            "limit": {"context": context, "output": output},
        }
        if is_claude_model(model_id) and model_supports_messages(item):
            anthropic_models[model_id] = entry
            anthropic_items.append({"id": model_id, **item})
        else:
            openai_models[model_id] = entry
            openai_items.append({"id": model_id, **item})

    if not openai_models and not anthropic_models:
        raise ConfigError("Error: NormaHub catalog contains no valid OpenCode models.")

    config = load_json_object(config_file, allow_jsonc=True)
    providers = config.get("provider")
    if not isinstance(providers, dict):
        providers = {}
        config["provider"] = providers

    existing_openai_key = ""
    if isinstance(providers.get("normahub"), dict):
        opts = providers["normahub"].get("options")
        if isinstance(opts, dict) and isinstance(opts.get("apiKey"), str):
            existing_openai_key = opts["apiKey"]

    env_placeholder = "{env:NORMAHUB_API_KEY}"
    use_inline = inline_key or (
        action == "sync-models"
        and bool(existing_openai_key)
        and existing_openai_key != env_placeholder
        and not api_key
    )
    key_value = (api_key or existing_openai_key) if use_inline else env_placeholder

    if openai_models:
        providers["normahub"] = {
            "npm": "@ai-sdk/openai-compatible",
            "name": "NormaHub (OpenAI)",
            "options": {
                "apiKey": key_value,
                "baseURL": OPENAI_BASE_URL,
            },
            "models": openai_models,
        }
    else:
        providers.pop("normahub", None)

    if anthropic_models:
        providers["normahub-anthropic"] = {
            "npm": "@ai-sdk/anthropic",
            "name": "NormaHub (Claude)",
            "options": {
                "apiKey": key_value,
                # @ai-sdk/anthropic appends /v1/messages itself, so omit /v1 here.
                "baseURL": ANTHROPIC_BASE_URL,
                "headers": {"Authorization": f"Bearer {key_value}"},
            },
            "models": anthropic_models,
        }
    else:
        providers.pop("normahub-anthropic", None)

    if "$schema" not in config:
        config["$schema"] = "https://opencode.ai/config.json"

    all_qualified: dict[str, str] = {}
    for mid in openai_models:
        all_qualified[mid] = f"normahub/{mid}"
    for mid in anthropic_models:
        all_qualified[mid] = f"normahub-anthropic/{mid}"

    current_model = config.get("model")
    if requested_model:
        if requested_model in all_qualified:
            config["model"] = all_qualified[requested_model]
        elif requested_model in set(all_qualified.values()):
            config["model"] = requested_model
        else:
            raise ConfigError(
                f"Error: requested OpenCode model '{requested_model}' is not available."
            )
    else:
        keep_existing = isinstance(current_model, str) and bool(current_model) and (
            (
                not current_model.startswith("normahub/")
                and not current_model.startswith("normahub-anthropic/")
            )
            or current_model in set(all_qualified.values())
        )
        if not keep_existing:
            best_oai = pick_best_model(openai_items, ("gpt-",))
            best_ant = pick_best_model(anthropic_items, ("claude-sonnet-", "claude-opus-"))
            if best_oai:
                config["model"] = f"normahub/{best_oai}"
            elif openai_models:
                config["model"] = f"normahub/{next(iter(openai_models))}"
            elif best_ant:
                config["model"] = f"normahub-anthropic/{best_ant}"
            else:
                config["model"] = f"normahub-anthropic/{next(iter(anthropic_models))}"

    oc_dir.mkdir(parents=True, exist_ok=True)
    write_with_backup(
        config_file,
        json.dumps(config, ensure_ascii=False, indent=2) + "\n",
        backup_dir,
        config_file.name,
    )
    print(
        f"Configured {len(openai_models) + len(anthropic_models)} NormaHub OpenCode model(s) "
        f"in {config_file}"
    )
    print(f"Default model: {config['model']}")
    if not use_inline:
        print('OpenCode auth uses env var: export NORMAHUB_API_KEY="<your-key>"')


def main() -> int:
    action = os.environ.get("NH_ACTION", "install").strip()
    tool_arg = os.environ.get("NH_TOOL", "all").strip()
    requested_model = os.environ.get("NH_MODEL", "").strip()
    inline_key = os.environ.get("NH_INLINE_KEY", "0").strip() == "1"
    catalog_path = os.environ.get("NH_CATALOG_FILE", "").strip()

    api_key = read_key_from_env()
    items: list[dict[str, Any]] = []
    if action in ("install", "sync-models"):
        items = load_catalog_items(catalog_path)

    tools = ["claude", "codex", "opencode"] if tool_arg == "all" else [tool_arg]
    for tool in tools:
        if tool == "claude":
            configure_claude(action, api_key, items, requested_model)
        elif tool == "codex":
            configure_codex(action, api_key, items, requested_model, inline_key)
        elif tool == "opencode":
            configure_opencode(action, api_key, items, requested_model, inline_key)
        else:
            raise ConfigError(f"Error: unknown tool '{tool}'")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ConfigError as err:
        eprint(str(err))
        raise SystemExit(1)
