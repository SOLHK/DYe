#!/usr/bin/env python3
"""Generate src/Settings/DKChangelogData.m from CHANGELOG.md.

The plugin shows "this version" / "all versions" release notes in the settings
version card. CHANGELOG.md is not shipped inside the dylib, so the notes are
compiled in as string literals. Re-run this script whenever CHANGELOG.md changes:

    python3 tools/gen-changelog-data.py
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "CHANGELOG.md")
OUT = os.path.join(ROOT, "src", "Settings", "DKChangelogData.m")

FILE_HINT = re.compile(r"\.(xm|m|mm|h|c|plist|md|sh|yml)\b|DK[A-Z][A-Za-z]+")


def strip_file_lists(text: str) -> str:
    """Drop trailing "（`a.xm`、`b.m`）" style source-file lists from headlines."""

    def repl(match: re.Match) -> str:
        inner = match.group(1)
        return "" if "`" in inner and FILE_HINT.search(inner) else match.group(0)

    return re.sub(r"（([^（）]*)）", repl, text)


def clean_line(line: str) -> str:
    line = line.rstrip()
    stripped = line.lstrip()
    indent = len(line) - len(stripped)
    if stripped.startswith("- "):
        body = stripped[2:]
        bullet = "• " if indent < 2 else "    ◦ "
    else:
        body = stripped
        bullet = ""
    body = strip_file_lists(body)
    body = body.replace("**", "").replace("`", "")
    body = re.sub(r"\s+：", "：", body)
    return (bullet + body).rstrip()


def parse(text: str):
    entries = []
    current = None
    for raw in text.splitlines():
        if raw.startswith("## "):
            if current:
                entries.append(current)
            current = [raw[3:].strip(), []]
            continue
        if current is None:
            continue
        if not raw.strip():
            continue
        current[1].append(clean_line(raw))
    if current:
        entries.append(current)
    return [(version, "\n".join(lines).strip()) for version, lines in entries if version]


def objc_literal(value: str) -> str:
    escaped = (value.replace("\\", "\\\\").replace("\"", "\\\"")
               .replace("\r", "").replace("\n", "\\n"))
    return '@"' + escaped + '"'


def main() -> int:
    with open(SRC, "r", encoding="utf-8") as handle:
        entries = parse(handle.read())
    if not entries:
        print("no changelog entries found", file=sys.stderr)
        return 1
    lines = [
        "//",
        "//  DKChangelogData.m",
        "//  由 tools/gen-changelog-data.py 根据 CHANGELOG.md 自动生成，请勿手改。",
        "//",
        "",
        '#import "DKChangelogData.h"',
        "",
        "NSArray<NSArray<NSString *> *> *DKChangelogEntries(void) {",
        "    static NSArray<NSArray<NSString *> *> *entries;",
        "    static dispatch_once_t once;",
        "    dispatch_once(&once, ^{",
        "        entries = @[",
    ]
    for version, body in entries:
        lines.append("            @[ %s,\n               %s ]," % (objc_literal(version), objc_literal(body)))
    lines += [
        "        ];",
        "    });",
        "    return entries;",
        "}",
        "",
    ]
    with open(OUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(lines))
    print("wrote %d entries to %s" % (len(entries), os.path.relpath(OUT, ROOT)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
