#!/usr/bin/env python3
"""Fail-Closed i18n & Zero-UI-Emoji checker for LooooooPictures.

Verifies:
1. scanned_swift_files > 0 and scanned_locale_files == 10 (exact 10 expected locales).
2. All 10 locale JSON files parse cleanly as UTF-8 flat string-to-string objects
   with zero duplicate keys and zero empty/whitespace-only values.
3. 100% key parity across all 10 locale JSON files (zero missing / extra keys)
   and consistent format placeholders (%@, %d, %lld, %.1f, {name}, etc.).
4. Every static t("...") localization key referenced in Sources/**/*.swift exists
   in all 10 locale JSON files.
5. Zero UI Emoji characters in Sources/**/*.swift string literals AND in all
   10 locale JSON values.
6. Exits non-zero on any failure.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Dict, List, Set, Tuple

EXPECTED_LOCALES: Tuple[str, ...] = (
    "zh-Hans",
    "zh-Hant",
    "en",
    "ja",
    "ko",
    "es",
    "fr",
    "de",
    "pt",
    "ru",
)

# Comprehensive Unicode UI Emoji & pictorial symbol detection.
# Intentionally avoids false positives on typography (° × · • — – …),
# arrows (← → ↑ ↓), macOS modifier symbols (⌘ ⇧ ⌥ ⌃ ⌫ ⏎), and CJK/Cyrillic/Latin text.
EMOJI_RE = re.compile(
    "["
    "\U0001F000-\U0001FAFF"  # Pictographs, Emoticons, Transport, Symbols Ext-A, Cards
    "\U00002600-\U000027BF"  # Misc Symbols & Dingbats (stars, checkmarks, warnings, hearts, etc.)
    "\U0000231A-\U0000231B"  # Watch, Hourglass
    "\U000023E9-\U000023F3"  # Media control & timers
    "\U000023F8-\U000023FA"  # Media control
    "\U000025AA-\U000025AB"  # Small squares
    "\U000025B6\U000025C0"   # Play/Reverse triangles
    "\U000025FB-\U000025FE"  # Medium squares
    "\U00002B05-\U00002B07"  # Heavy arrows
    "\U00002B1B-\U00002B1C"  # Large squares
    "\U00002B50\U00002B55"   # Star, heavy circle
    "\U00003030\U0000303D"   # Wavy dash, part alternation mark
    "\U00003297\U00003299"   # Circled ideograph congratulation/secret
    "\U0000FE0F"             # Variation Selector-16 (emoji presentation)
    "\U0000200D"             # Zero Width Joiner
    "\U000020E3"             # Combining Enclosing Keycap
    "]"
)

# Matches C-style / Swift printf placeholders (%@, %d, %lld, %.1f, %1$@, etc.)
# and brace placeholders ({count}, {name}, etc.). Excludes literal %%.
PLACEHOLDER_RE = re.compile(
    r"(?<!%)(?:%(?:\d+\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?[@dDuUxXoOfeEgGcCsSpfaA])"
    r"|\{[a-zA-Z_][a-zA-Z0-9_]*\}"
)


def strip_swift_comments(source: str) -> str:
    """Replace Swift // and nested /* ... */ comments with spaces, preserving newlines and strings."""
    out: List[str] = []
    n = len(source)
    i = 0
    while i < n:
        ch = source[i]
        # Line comment
        if ch == "/" and i + 1 < n and source[i + 1] == "/":
            out.append("  ")
            i += 2
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
            continue
        # Block comment (Swift supports nested block comments)
        if ch == "/" and i + 1 < n and source[i + 1] == "*":
            depth = 1
            out.append("  ")
            i += 2
            while i < n and depth > 0:
                if source[i] == "/" and i + 1 < n and source[i + 1] == "*":
                    depth += 1
                    out.append("  ")
                    i += 2
                elif source[i] == "*" and i + 1 < n and source[i + 1] == "/":
                    depth -= 1
                    out.append("  ")
                    i += 2
                else:
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
            continue
        # Raw or normal string literal: preserve verbatim
        if ch == "#" or ch == '"':
            hashes = 0
            j = i
            while j < n and source[j] == "#":
                hashes += 1
                j += 1
            if j < n and source[j] == '"':
                is_multiline = source[j : j + 3] == '"""'
                delim_quotes = 3 if is_multiline else 1
                start_end = j + delim_quotes
                out.append(source[i:start_end])
                i = start_end
                close_seq = ('"' * delim_quotes) + ("#" * hashes)
                escape_seq = "\\" + ("#" * hashes)
                while i < n:
                    if source.startswith(escape_seq, i) and i + len(escape_seq) < n:
                        out.append(source[i : i + len(escape_seq) + 1])
                        i += len(escape_seq) + 1
                        continue
                    if source.startswith(close_seq, i):
                        out.append(close_seq)
                        i += len(close_seq)
                        break
                    out.append(source[i])
                    i += 1
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def extract_swift_string_literals(source: str) -> List[Tuple[int, str]]:
    """Return list of (1-based line number, literal content) from Swift source (comments ignored)."""
    cleaned = strip_swift_comments(source)
    literals: List[Tuple[int, str]] = []
    n = len(cleaned)
    i = 0
    line = 1
    while i < n:
        ch = cleaned[i]
        if ch == "\n":
            line += 1
            i += 1
            continue
        if ch == "#" or ch == '"':
            hashes = 0
            j = i
            while j < n and cleaned[j] == "#":
                hashes += 1
                j += 1
            if j < n and cleaned[j] == '"':
                start_line = line
                is_multiline = cleaned[j : j + 3] == '"""'
                delim_quotes = 3 if is_multiline else 1
                i = j + delim_quotes
                close_seq = ('"' * delim_quotes) + ("#" * hashes)
                escape_seq = "\\" + ("#" * hashes)
                buf: List[str] = []
                while i < n:
                    if cleaned.startswith(escape_seq, i) and i + len(escape_seq) < n:
                        seg = cleaned[i : i + len(escape_seq) + 1]
                        buf.append(seg)
                        line += seg.count("\n")
                        i += len(escape_seq) + 1
                        continue
                    if cleaned.startswith(close_seq, i):
                        i += len(close_seq)
                        break
                    if cleaned[i] == "\n":
                        line += 1
                    buf.append(cleaned[i])
                    i += 1
                literals.append((start_line, "".join(buf)))
                continue
        i += 1
    return literals


# Matches calls like t("key"), L10n.shared.t("key"), l10n.t("key", args...)
STATIC_T_CALL_RE = re.compile(
    r'(?<![A-Za-z0-9_])t\s*\(\s*"([^"\\\n]+)"(?:\s*,|\s*\))'
)
DYNAMIC_T_CALL_RE = re.compile(
    r'(?<![A-Za-z0-9_])t\s*\(\s*"([^"\n]*\\\([^"\n]*)"'
)


def parse_json_no_duplicates(path: Path) -> Tuple[Dict[str, str], List[str]]:
    """Parse UTF-8 JSON file, failing on duplicate keys or non-string entries."""
    errors: List[str] = []
    seen_duplicates: List[str] = []

    def hook(pairs: List[Tuple[str, object]]) -> Dict[str, object]:
        obj: Dict[str, object] = {}
        for k, v in pairs:
            if k in obj:
                seen_duplicates.append(k)
            obj[k] = v
        return obj

    try:
        raw = path.read_text(encoding="utf-8")
    except Exception as exc:
        return {}, [f"{path.name}: failed to read UTF-8 ({exc})"]

    try:
        data = json.loads(raw, object_pairs_hook=hook)
    except json.JSONDecodeError as exc:
        return {}, [f"{path.name}: invalid JSON at line {exc.lineno} col {exc.colno}: {exc.msg}"]

    if not isinstance(data, dict):
        return {}, [f"{path.name}: top-level JSON must be an object, got {type(data).__name__}"]

    if seen_duplicates:
        errors.append(f"{path.name}: duplicate JSON keys: {', '.join(sorted(set(seen_duplicates)))}")

    typed: Dict[str, str] = {}
    for k, v in data.items():
        if not isinstance(k, str) or not k.strip():
            errors.append(f"{path.name}: invalid or empty key {k!r}")
            continue
        if not isinstance(v, str):
            errors.append(f"{path.name}: key {k!r} has non-string value ({type(v).__name__})")
            continue
        if not v.strip():
            errors.append(f"{path.name}: key {k!r} has empty/whitespace value")
            continue
        typed[k] = v

    return typed, errors


def find_emojis(text: str) -> List[Tuple[str, str]]:
    """Return list of (char, U+XXXX) for any emoji characters found in text."""
    hits: List[Tuple[str, str]] = []
    for match in EMOJI_RE.finditer(text):
        ch = match.group(0)
        hits.append((ch, f"U+{ord(ch):04X}"))
    return hits


def extract_placeholders(text: str) -> Counter:
    # Remove escaped literal %% before scanning
    cleaned = text.replace("%%", "")
    return Counter(PLACEHOLDER_RE.findall(cleaned))


def run_check(root: Path) -> int:
    errors: List[str] = []
    warnings: List[str] = []

    sources_dir = root / "Sources"
    locales_dir = root / "Sources" / "LooooooPictures" / "Resources" / "Locales"

    # 1. Scan Swift files (Fail-Closed: must be > 0)
    swift_files = sorted(sources_dir.rglob("*.swift")) if sources_dir.exists() else []
    if len(swift_files) == 0:
        errors.append(f"Fail-Closed: scanned_swift_files == 0 under {sources_dir}")

    # 2. Scan Locale JSON files (Fail-Closed: must be exact 10)
    locale_files = sorted(locales_dir.glob("*.json")) if locales_dir.exists() else []
    found_codes = [p.stem for p in locale_files]
    expected_set = set(EXPECTED_LOCALES)
    found_set = set(found_codes)

    if len(locale_files) != len(EXPECTED_LOCALES):
        errors.append(
            f"Fail-Closed: scanned_locale_files == {len(locale_files)}, expected {len(EXPECTED_LOCALES)} "
            f"in {locales_dir}"
        )
    missing_locales = sorted(expected_set - found_set)
    extra_locales = sorted(found_set - expected_set)
    if missing_locales:
        errors.append(f"Missing locale JSON files: {', '.join(missing_locales)}")
    if extra_locales:
        errors.append(f"Unexpected extra locale JSON files: {', '.join(extra_locales)}")

    # 3. Parse all found locale files
    dictionaries: Dict[str, Dict[str, str]] = {}
    for path in locale_files:
        parsed, parse_errs = parse_json_no_duplicates(path)
        errors.extend(parse_errs)
        dictionaries[path.stem] = parsed

        # Check zero emoji in localized strings
        for k, v in parsed.items():
            emoji_hits = find_emojis(v)
            if emoji_hits:
                codes = ", ".join(code for _, code in emoji_hits)
                errors.append(f"UI Emoji forbidden in {path.name} key {k!r}: {codes}")

    # 4. Verify 100% key parity across all 10 locales + placeholder parity
    all_locale_keys: Set[str] = set()
    for d in dictionaries.values():
        all_locale_keys.update(d.keys())

    if len(all_locale_keys) == 0:
        errors.append("Fail-Closed: total_locale_keys == 0 across locale JSON files")

    for code in EXPECTED_LOCALES:
        if code not in dictionaries:
            continue
        d = dictionaries[code]
        missing = sorted(all_locale_keys - set(d.keys()))
        if missing:
            errors.append(
                f"{code}.json missing {len(missing)} key(s): "
                + ", ".join(missing[:20])
                + (" ..." if len(missing) > 20 else "")
            )

    # Placeholder consistency check against en.json (if present)
    ref_code = "en" if "en" in dictionaries else (next(iter(dictionaries), None))
    if ref_code and dictionaries.get(ref_code):
        ref_dict = dictionaries[ref_code]
        for code, d in sorted(dictionaries.items()):
            if code == ref_code:
                continue
            for k, ref_val in ref_dict.items():
                if k not in d:
                    continue
                ref_ph = extract_placeholders(ref_val)
                cur_ph = extract_placeholders(d[k])
                if ref_ph != cur_ph:
                    errors.append(
                        f"Placeholder mismatch in {code}.json for key {k!r}: "
                        f"expected {dict(ref_ph)} (from {ref_code}.json), got {dict(cur_ph)}"
                    )

    # 5. Scan Swift files for static t("...") keys and UI Emoji in string literals
    referenced_keys: Dict[str, List[str]] = {}
    dynamic_patterns: List[str] = []

    for sf in swift_files:
        rel = sf.relative_to(root).as_posix()
        try:
            text = sf.read_text(encoding="utf-8")
        except Exception as exc:
            errors.append(f"{rel}: failed to read UTF-8 ({exc})")
            continue

        stripped = strip_swift_comments(text)

        # Extract static t("...") keys (supports multiline calls)
        for m in STATIC_T_CALL_RE.finditer(stripped):
            key = m.group(1)
            line_idx = stripped.count("\n", 0, m.start()) + 1
            referenced_keys.setdefault(key, []).append(f"{rel}:{line_idx}")
        for m in DYNAMIC_T_CALL_RE.finditer(stripped):
            line_idx = stripped.count("\n", 0, m.start()) + 1
            dynamic_patterns.append(f"{rel}:{line_idx} -> {m.group(1)}")

        # Check Swift string literals for UI Emoji
        for line_no, literal in extract_swift_string_literals(text):
            emoji_hits = find_emojis(literal)
            if emoji_hits:
                codes = ", ".join(code for _, code in emoji_hits)
                snippet = literal.replace("\n", "\\n")[:60]
                errors.append(
                    f"UI Emoji forbidden in {rel}:{line_no} string literal ({codes}): {snippet!r}"
                )

    # Verify every static t("...") key exists in all 10 locales
    for key, locations in sorted(referenced_keys.items()):
        missing_in = [
            code for code in EXPECTED_LOCALES
            if code not in dictionaries or key not in dictionaries[code]
        ]
        if missing_in:
            loc_preview = ", ".join(locations[:3])
            errors.append(
                f"Referenced key {key!r} (at {loc_preview}) missing in: {', '.join(missing_in)}"
            )

    # Report unreferenced keys as informational note if dynamic patterns exist, or warning
    unreferenced = sorted(all_locale_keys - set(referenced_keys.keys()))
    if unreferenced and not dynamic_patterns:
        warnings.append(
            f"{len(unreferenced)} key(s) in JSON not matched by static t(\"...\") calls "
            f"(may be dynamically constructed or contract-reserved): "
            + ", ".join(unreferenced[:10])
            + (" ..." if len(unreferenced) > 10 else "")
        )

    # Summary output
    print("=== LooooooPictures i18n & Zero-Emoji Verification ===")
    print(f"Project root:          {root}")
    print(f"scanned_swift_files:   {len(swift_files)}")
    print(f"scanned_locale_files:  {len(locale_files)} / {len(EXPECTED_LOCALES)}")
    print(f"total_locale_keys:     {len(all_locale_keys)}")
    print(f"referenced_static_keys:{len(referenced_keys)}")
    print(f"dynamic_key_patterns:  {len(dynamic_patterns)}")

    if warnings:
        print("\nNotes:")
        for w in warnings:
            print(f"  [NOTE] {w}")

    if errors:
        print(f"\nFAIL ({len(errors)} error(s)):")
        for err in errors:
            print(f"  [ERROR] {err}")
        return 1

    print("\nPASS: 10-language i18n parity, Swift key coverage, and Zero-UI-Emoji verified.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify 10-language i18n parity and Zero UI Emoji.")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root directory (defaults to parent of scripts/).",
    )
    args = parser.parse_args()
    return run_check(args.root.resolve())


if __name__ == "__main__":
    sys.exit(main())
