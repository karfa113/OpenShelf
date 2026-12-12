#!/usr/bin/env python3
"""Daily Boichitro.in catalogue crawler. Saves/updates books.json."""
from __future__ import annotations

import html
import json
import logging
import os
import re
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import requests
from bs4 import BeautifulSoup

BASE_URL = os.getenv("BOICHITRO_BASE_URL", "https://boichitro.in").rstrip("/")
API_URL = os.getenv(
    "BOICHITRO_PRODUCTS_API",
    f"{BASE_URL}/wp-json/wc/store/v1/products",
)
OUTPUT_FILE = Path(os.getenv("OUTPUT_FILE", str(Path(__file__).with_name("boichitro.json"))))
PER_PAGE = min(max(int(os.getenv("PER_PAGE", "100")), 1), 100)
REQUEST_DELAY = float(os.getenv("REQUEST_DELAY", "0.4"))
TIMEOUT = int(os.getenv("REQUEST_TIMEOUT", "30"))
MAX_RETRIES = int(os.getenv("MAX_RETRIES", "4"))

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO").upper(),
    format="%(asctime)s | %(levelname)s | %(message)s",
)
log = logging.getLogger("boichitro-crawler")
SESSION = requests.Session()
SESSION.headers.update({
    "User-Agent": "OpenShelfCatalogueSync/1.0 (+daily public catalogue sync)",
    "Accept": "application/json, text/plain, */*",
})


def clean_text(value: Any) -> str | None:
    if value is None:
        return None
    if isinstance(value, list):
        value = ", ".join(str(x) for x in value if x)
    text = BeautifulSoup(html.unescape(str(value)), "html.parser").get_text(" ", strip=True)
    text = re.sub(r"\s+", " ", text).strip()
    return text or None


def unique(values: list[str]) -> list[str]:
    result, seen = [], set()
    for value in values:
        value = clean_text(value) or ""
        key = value.casefold()
        if value and key not in seen:
            result.append(value)
            seen.add(key)
    return result


def get_json(url: str, params: dict[str, Any] | None = None) -> requests.Response:
    last_error = None
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            response = SESSION.get(url, params=params, timeout=TIMEOUT)
            response.raise_for_status()
            return response
        except requests.RequestException as exc:
            last_error = exc
            if attempt == MAX_RETRIES:
                break
            wait = min(2 ** attempt, 20)
            log.warning("Request failed (%s/%s): %s; retrying in %ss", attempt, MAX_RETRIES, exc, wait)
            time.sleep(wait)
    raise RuntimeError(f"Could not fetch {url}: {last_error}")


def attribute_values(product: dict[str, Any]) -> dict[str, list[str]]:
    found: dict[str, list[str]] = {}
    for attr in product.get("attributes") or []:
        name = clean_text(attr.get("name")) or ""
        terms = attr.get("terms") or []
        vals = [clean_text(t.get("name")) for t in terms if isinstance(t, dict)]
        vals = [v for v in vals if v]
        if name and vals:
            found[name.casefold()] = vals
    return found


def match_attribute(attrs: dict[str, list[str]], words: tuple[str, ...]) -> list[str]:
    values: list[str] = []
    for key, vals in attrs.items():
        if any(word in key for word in words):
            values.extend(vals)
    return unique(values)



def is_valid_isbn(value: str) -> bool:
    """Validate an ISBN-10 or ISBN-13 after removing separators."""
    value = re.sub(r"[-\s]", "", value).upper()
    if len(value) == 13 and value.isdigit() and value.startswith(("978", "979")):
        total = sum(int(digit) * (1 if index % 2 == 0 else 3) for index, digit in enumerate(value))
        return total % 10 == 0
    if len(value) == 10 and value[:9].isdigit() and (value[9].isdigit() or value[9] == "X"):
        total = sum((10 - index) * (10 if digit == "X" else int(digit)) for index, digit in enumerate(value))
        return total % 11 == 0
    return False

def extract_isbn(product: dict[str, Any]) -> str | None:
    """Find ISBNs in product attributes and public descriptions; never treat SKU as ISBN."""
    candidates: list[str] = []
    isbn_attribute_values: list[str] = []
    for attr in product.get("attributes") or []:
        if not isinstance(attr, dict):
            continue
        name = clean_text(attr.get("name")) or ""
        terms = attr.get("terms") or []
        values = [clean_text(term.get("name")) for term in terms if isinstance(term, dict)]
        values.extend(clean_text(value) for value in (attr.get("options") or []) if value)
        values = [value for value in values if value]
        if "isbn" in name.casefold() or "আইএসবিএন" in name:
            isbn_attribute_values.extend(values)
    # Prefer explicitly labelled ISBN attributes over incidental text matches.
    sources = isbn_attribute_values + [
        clean_text(product.get("description")) or "",
        clean_text(product.get("short_description")) or "",
        clean_text(product.get("name")) or "",
    ]
    pattern = re.compile(r"(?<![A-Za-z0-9])(?:97[89][\d\s-]{10,16}|[\dXx][\d\s-]{8,15}[\dXx])(?![A-Za-z0-9])")
    for source in sources:
        for match in pattern.findall(source):
            normalized = re.sub(r"[-\s]", "", match).upper()
            # Try the full candidate, then avoid accepting a longer surrounding number.
            if is_valid_isbn(normalized):
                candidates.append(normalized)
            else:
                digits = re.sub(r"[^0-9X]", "", normalized)
                for length in (13, 10):
                    for start in range(max(0, len(digits) - length + 1)):
                        possible = digits[start:start + length]
                        if len(possible) == length and is_valid_isbn(possible):
                            candidates.append(possible)
    return candidates[0] if candidates else None

def name_parts(product: dict[str, Any]) -> list[str]:
    """Product names follow 'Title | Author | Bengali title | Bengali author' (pipes may be single or doubled)."""
    name = clean_text(product.get("name")) or ""
    return [part.strip() for part in re.split(r"\|+", name) if part.strip()]


def joined(values: list[str]) -> str | None:
    return ", ".join(values) if values else None


def page_count(attrs: dict[str, list[str]]) -> int | None:
    for value in match_attribute(attrs, ("page", "পৃষ্ঠা")):
        number = re.search(r"\d+", value)
        if number:
            return int(number.group())
    return None


def extract_book(product: dict[str, Any]) -> dict[str, Any]:
    attrs = attribute_values(product)
    parts = name_parts(product)
    categories = unique([
        clean_text(c.get("name")) for c in (product.get("categories") or [])
        if isinstance(c, dict)
    ])
    tags = unique([
        clean_text(t.get("name")) for t in (product.get("tags") or [])
        if isinstance(t, dict)
    ])
    author = match_attribute(attrs, ("author", "writer", "লেখক", "রচয়িতা"))
    publisher = match_attribute(attrs, ("publisher", "প্রকাশক", "প্রকাশনা"))
    genre = match_attribute(attrs, ("genre", "subject", "বিষয়", "ধরন"))

    # Fall back to the name layout or tags when the store omits author/publisher attributes.
    if not author and len(parts) > 1:
        author = [parts[1]]
    if not publisher:
        publisher = [t for t in tags if any(x in t.casefold() for x in ("publisher:", "প্রকাশক:"))]

    return {
        "id": str(product.get("id", "")),
        "isbn": extract_isbn(product),
        "title": parts[0] if parts else None,
        "author": joined(author),
        "publisher": joined(publisher),
        "pages": page_count(attrs),
        "genres": unique(categories + genre),
    }


def load_existing() -> dict[str, dict[str, Any]]:
    if not OUTPUT_FILE.exists():
        return {}
    try:
        data = json.loads(OUTPUT_FILE.read_text(encoding="utf-8"))
        books = data.get("books", []) if isinstance(data, dict) else data
        return {str(b["id"]): b for b in books if isinstance(b, dict) and b.get("id")}
    except (json.JSONDecodeError, OSError, TypeError) as exc:
        raise RuntimeError(f"Existing {OUTPUT_FILE} is unreadable; refusing to overwrite it: {exc}")


def crawl_all() -> list[dict[str, Any]]:
    products: list[dict[str, Any]] = []
    page = 1
    total_pages = None
    while True:
        params = {"page": page, "per_page": PER_PAGE, "catalog_visibility": "any"}
        response = get_json(API_URL, params=params)
        try:
            batch = response.json()
        except ValueError as exc:
            raise RuntimeError(f"API did not return JSON on page {page}") from exc
        if not isinstance(batch, list):
            raise RuntimeError(f"Unexpected API response on page {page}: expected a JSON array")
        if total_pages is None:
            header = response.headers.get("X-WP-TotalPages")
            total_pages = int(header) if header and header.isdigit() else None
        products.extend(batch)
        log.info("Fetched page %s: %s products (total so far: %s)", page, len(batch), len(products))
        if not batch or len(batch) < PER_PAGE:
            break
        if total_pages is not None and page >= total_pages:
            break
        page += 1
        time.sleep(REQUEST_DELAY)
    return products


def main() -> int:
    run_time = datetime.now(timezone.utc).isoformat(timespec="seconds")
    log.info("Starting Boichitro crawl: %s", API_URL)
    existing = load_existing()
    raw_products = crawl_all()
    if not raw_products:
        raise RuntimeError("The API returned zero products; refusing to replace the existing catalogue")

    added = updated = 0
    current: dict[str, dict[str, Any]] = {}
    for raw in raw_products:
        book = extract_book(raw)
        book_id = book["id"]
        if not book_id:
            continue
        old = existing.get(book_id)
        if old:
            # Preserve previous values if the source omits a field on a later scan.
            for key in ("isbn", "author", "publisher", "pages", "genres"):
                if not book.get(key) and old.get(key):
                    book[key] = old[key]
            updated += 1
        else:
            added += 1
        current[book_id] = book

    ordered = sorted(current.values(), key=lambda b: (b.get("title") or "").casefold())
    output = {
        "source": BASE_URL,
        "last_synced_at": run_time,
        "total_books": len(ordered),
        "new_books_this_run": added,
        "updated_books_this_run": updated,
        "books": ordered,
    }
    OUTPUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    temp_file = OUTPUT_FILE.with_suffix(OUTPUT_FILE.suffix + ".tmp")
    temp_file.write_text(json.dumps(output, ensure_ascii=False, indent=2), encoding="utf-8")
    temp_file.replace(OUTPUT_FILE)
    log.info("Finished. New: %s | updated: %s | total saved: %s | file: %s", added, updated, len(ordered), OUTPUT_FILE)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception:
        log.exception("Crawler failed")
        raise SystemExit(1)
