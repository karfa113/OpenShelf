#!/usr/bin/env python3
"""ISBN lookup across the publisher catalogue folders.

Usage:
    python lookup.py 9788199297562
    python lookup.py 978-81-99297-56-2 0306406152
    python lookup.py                 # prompts for an ISBN
    python lookup.py --json 9788199297562

Search order:
    1. every individual publisher folder (ananda-crawler/ananda.json,
       patrabharati-crawler/patrabharati.json, patrapath-crawler/patrapath.json,
       and any future `<name>-crawler/<name>.json`),
    2. the aggregated Boichitro catalogue (boichitro-crawler/boichitro.json).

The first catalogue containing the ISBN wins. ISBN-10 and ISBN-13 forms of the
same book are treated as equal.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent
FALLBACK_NAME = "boichitro"

DISPLAY_FIELDS = (
    ("title", "Title"),
    ("author", "Author"),
    ("publisher", "Publisher"),
    ("pages", "Pages"),
    ("genres", "Genres"),
)


# --------------------------------------------------------------------------- #
# ISBN handling
# --------------------------------------------------------------------------- #
def clean_isbn(raw: Any) -> str:
    return re.sub(r"[^0-9Xx]", "", str(raw or "")).upper()


def is_valid_isbn(raw: Any) -> bool:
    """True for a well-formed ISBN-10/ISBN-13 with a correct check digit."""
    isbn = clean_isbn(raw)
    if len(isbn) == 10:
        if not re.fullmatch(r"\d{9}[\dX]", isbn):
            return False
        total = sum((10 - i) * (10 if c == "X" else int(c)) for i, c in enumerate(isbn))
        return total % 11 == 0
    if len(isbn) == 13:
        if not isbn.isdigit():
            return False
        total = sum((1 if i % 2 == 0 else 3) * int(c) for i, c in enumerate(isbn))
        return total % 10 == 0
    return False


def isbn13_from_10(isbn10: str) -> str | None:
    isbn10 = clean_isbn(isbn10)
    if len(isbn10) != 10 or not isbn10[:9].isdigit():
        return None
    body = "978" + isbn10[:9]
    check = (10 - sum((1 if i % 2 == 0 else 3) * int(c) for i, c in enumerate(body)) % 10) % 10
    return body + str(check)


def isbn10_from_13(isbn13: str) -> str | None:
    isbn13 = clean_isbn(isbn13)
    if len(isbn13) != 13 or not isbn13.isdigit() or not isbn13.startswith("978"):
        return None
    body = isbn13[3:12]
    total = sum((10 - i) * int(c) for i, c in enumerate(body))
    check = (11 - total % 11) % 11
    return body + ("X" if check == 10 else str(check))


def isbn_variants(raw: Any) -> set[str]:
    """All equivalent forms of a valid ISBN (itself, 10<->13)."""
    isbn = clean_isbn(raw)
    if not is_valid_isbn(isbn):
        return set()
    variants = {isbn}
    if len(isbn) == 10:
        converted = isbn13_from_10(isbn)
    else:
        converted = isbn10_from_13(isbn)
    if converted:
        variants.add(converted)
    return variants


# --------------------------------------------------------------------------- #
# Catalogues
# --------------------------------------------------------------------------- #
def discover_sources(root: Path | None = None) -> list[tuple[str, Path]]:
    """Every ``<name>-crawler/<name>.json`` except the Boichitro fallback."""
    root = root or ROOT
    sources: list[tuple[str, Path]] = []
    for folder in sorted(root.glob("*-crawler")):
        if not folder.is_dir():
            continue
        name = folder.name[: -len("-crawler")]
        if name == FALLBACK_NAME:
            continue
        candidate = folder / f"{name}.json"
        if candidate.exists():
            sources.append((name, candidate))
    return sources


def load_catalogue(path: Path) -> list[dict[str, Any]]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if isinstance(data, dict):
        books = data.get("books")
        return books if isinstance(books, list) else []
    return data if isinstance(data, list) else []


def find_in_catalogue(books: list[dict[str, Any]], variants: set[str]) -> list[dict[str, Any]]:
    matches = []
    for book in books:
        if not isinstance(book, dict):
            continue
        if clean_isbn(book.get("isbn")) in variants:
            matches.append(book)
    return matches


def lookup(
    raw_isbn: Any,
    root: Path | None = None,
    cache: dict[Path, list[dict[str, Any]]] | None = None,
) -> dict[str, Any]:
    """Search publisher folders first, then Boichitro.

    Returns ``{"query", "isbn", "valid", "source", "matches"}``.
    """
    root = root or ROOT
    cache = cache if cache is not None else {}
    variants = isbn_variants(raw_isbn)
    result: dict[str, Any] = {
        "query": str(raw_isbn),
        "isbn": clean_isbn(raw_isbn),
        "valid": bool(variants),
        "source": None,
        "matches": [],
    }
    if not variants:
        return result

    ordered: list[tuple[str, Path]] = discover_sources(root)
    fallback = root / "boichitro-crawler" / "boichitro.json"
    if fallback.exists():
        ordered.append((FALLBACK_NAME, fallback))

    for name, path in ordered:
        if path not in cache:
            cache[path] = load_catalogue(path)
        matches = find_in_catalogue(cache[path], variants)
        if matches:
            result["source"] = name
            result["matches"] = matches
            break
    return result


def format_result(result: dict[str, Any]) -> str:
    if not result["valid"]:
        return f"{result['query']!r} is not a valid ISBN (checksum failed)."
    if not result["matches"]:
        return f"No book found for ISBN {result['isbn']}."
    lines = []
    for book in result["matches"]:
        lines.append(f"Found in {result['source']}: {book.get('title') or '(untitled)'}")
        lines.append(f"  ISBN:      {book.get('isbn')}")
        for key, label in DISPLAY_FIELDS:
            if key == "title":
                continue
            value = book.get(key)
            if isinstance(value, list):
                value = ", ".join(str(item) for item in value)
            lines.append(f"  {label + ':':<10} {value if value not in (None, '') else '-'}")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Look up an ISBN across the publisher catalogues.")
    parser.add_argument("isbns", nargs="*", help="one or more ISBNs (10 or 13, hyphens allowed)")
    parser.add_argument("--json", action="store_true", help="print the raw result as JSON")
    args = parser.parse_args(argv)

    queries = args.isbns
    if not queries:
        if sys.stdin.isatty():
            queries = [input("ISBN: ").strip()]
        else:
            queries = [line.strip() for line in sys.stdin if line.strip()]
    if not queries:
        parser.error("no ISBN given")

    cache: dict[Path, list[dict[str, Any]]] = {}
    results = [lookup(query, cache=cache) for query in queries]

    if args.json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
    else:
        for index, result in enumerate(results):
            if index:
                print()
            print(format_result(result))
    return 0 if any(r["matches"] for r in results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
