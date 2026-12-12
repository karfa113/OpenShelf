#!/usr/bin/env python3
"""Crawl the public Patrapath Prakashani store into a minimal catalogue file.

patrapath.com is a Next.js storefront. Product URLs come from its product
sitemap, and each product page is server-rendered with a specifications table
(ISBN, Pages, Brand, Category, Genre, ...) and an "Author" highlights section.

Fields saved per book: ISBN, Title, Author, Publisher, Pages, Genres, plus an
internal ``id``. Descriptions and image URLs are never stored.
"""
from __future__ import annotations

import json
import logging
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import requests
from bs4 import BeautifulSoup

SITE = "https://www.patrapath.com"
SITEMAP_INDEX = f"{SITE}/sitemap.xml"
OUTPUT_FILE = Path(__file__).with_name("patrapath.json")

PUBLISHER = "Patrapath Prakashani"
HEADERS = {"User-Agent": "PatrapathCatalogueBot/1.0 (+personal catalogue sync; contact: site owner)"}
WORKERS = 6
MAX_RETRIES = 3
REQUEST_TIMEOUT = 60

BENGALI_RE = re.compile(r"[\u0980-\u09FF]+")

log = logging.getLogger("patrapath")
_thread_local = threading.local()


def _session() -> requests.Session:
    session = getattr(_thread_local, "session", None)
    if session is None:
        session = requests.Session()
        session.headers.update(HEADERS)
        _thread_local.session = session
    return session


def get(url: str, *, attempts: int = MAX_RETRIES) -> requests.Response:
    last: Exception | None = None
    for attempt in range(attempts):
        try:
            response = _session().get(url, timeout=REQUEST_TIMEOUT)
            response.raise_for_status()
            return response
        except requests.RequestException as exc:  # pragma: no cover - network
            last = exc
            if attempt + 1 < attempts:
                time.sleep(min(2 ** attempt, 10))
    assert last is not None
    raise last


# --------------------------------------------------------------------------- #
# Field extraction
# --------------------------------------------------------------------------- #
def clean_text(value: Any) -> str | None:
    if value is None:
        return None
    text = re.sub(r"\s+", " ", str(value)).strip()
    return text or None


def is_valid_isbn(value: str | None) -> bool:
    """True for a well-formed ISBN-10/ISBN-13 with a correct check digit."""
    if not value:
        return False
    isbn = re.sub(r"[^0-9Xx]", "", value).upper()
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


def normalize_isbn(raw: Any) -> str | None:
    if not raw:
        return None
    candidate = re.sub(r"[^0-9Xx]", "", str(raw)).upper()
    return candidate if is_valid_isbn(candidate) else None


def english_only(text: str | None) -> str | None:
    """Drop Bengali runs from a mixed name, keeping the Latin-script part."""
    if not text:
        return None
    stripped = BENGALI_RE.sub(" ", text)
    stripped = re.sub(r"[\(\[\{]\s*[\)\]\}]", " ", stripped)
    stripped = re.sub(r"\s*\|\s*", " ", stripped)
    return clean_text(re.sub(r"\s+", " ", stripped).strip(" |,-"))


def title_from_h1(text: str | None) -> str | None:
    """Prefer the English half of ``English | Bengali`` headings."""
    text = clean_text(text)
    if not text:
        return None
    parts = [clean_text(part) for part in text.split("|")]
    parts = [part for part in parts if part]
    if not parts:
        return None
    for part in parts:
        if re.search(r"[A-Za-z]", part):
            return part
    return parts[0]


def author_from_highlights(value: str | None) -> str | None:
    """Normalise ``ENGLISH | bengali ENGLISH`` author text into a display name."""
    value = clean_text(value)
    if not value:
        return None
    english = english_only(value)
    return english or value


def parse_features(rows: dict[str, str]) -> dict[str, Any]:
    """Map the specifications table onto our fields."""
    genres: list[str] = []
    for key in ("Category", "Genre"):
        value = clean_text(rows.get(key))
        if not value:
            continue
        for part in value.split("/"):
            part = clean_text(part)
            if part and part not in genres:
                genres.append(part)
    return {
        "isbn": normalize_isbn(rows.get("ISBN")),
        "pages": page_count(rows.get("Pages")),
        "publisher": clean_text(rows.get("Brand")) or PUBLISHER,
        "genres": genres or None,
    }


def page_count(raw: Any) -> int | None:
    if raw is None:
        return None
    match = re.search(r"\d+", str(raw))
    if not match:
        return None
    value = int(match.group())
    return value if value > 0 else None


def parse_product(html: str) -> dict[str, Any]:
    soup = BeautifulSoup(html, "html.parser")

    h1 = soup.find("h1")
    title = title_from_h1(h1.get_text(" ", strip=True) if h1 else None)

    rows: dict[str, str] = {}
    for name_cell in soup.select("td.features-table-name"):
        value_cell = name_cell.find_next_sibling("td")
        key = clean_text(name_cell.get_text(" ", strip=True))
        if key and key not in rows:
            rows[key] = clean_text(value_cell.get_text(" ", strip=True)) if value_cell else ""

    highlights: dict[str, str] = {}
    for title_node in soup.select(".product-highlights-title"):
        key = clean_text(title_node.get_text(" ", strip=True))
        container = title_node.find_parent()
        value_node = container.select_one(".product-highlights-list") if container else None
        if key and value_node and key not in highlights:
            highlights[key] = clean_text(value_node.get_text(" ", strip=True)) or ""

    features = parse_features(rows)
    return {
        "title": title,
        "author": author_from_highlights(highlights.get("Author")),
        **features,
    }


# --------------------------------------------------------------------------- #
# Crawling
# --------------------------------------------------------------------------- #
def product_urls() -> list[str]:
    """Read the product sitemap(s) listed in the sitemap index."""
    index = get(SITEMAP_INDEX).text
    sitemaps = re.findall(r"<loc>(.*?)</loc>", index)
    product_maps = [url for url in sitemaps if "product" in url.lower()]
    if not product_maps:
        product_maps = sitemaps
    urls: list[str] = []
    for sitemap in product_maps:
        for loc in re.findall(r"<loc>(.*?)</loc>", get(sitemap).text):
            if loc not in urls:
                urls.append(loc)
    return urls


def slug_from_url(url: str) -> str:
    return urlparse(url).path.rstrip("/").rsplit("/", 1)[-1]


def crawl_product(url: str) -> dict[str, Any]:
    slug = slug_from_url(url)
    try:
        parsed = parse_product(get(url).text)
    except requests.RequestException as exc:  # pragma: no cover - network
        log.warning("failed %s: %s", slug, exc)
        parsed = {"title": None, "author": None, "isbn": None, "pages": None,
                  "publisher": None, "genres": None}
    return {"id": slug, **parsed}


def crawl_all(urls: list[str]) -> list[dict[str, Any]]:
    products: list[dict[str, Any]] = []
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = {pool.submit(crawl_product, url): url for url in urls}
        for index, future in enumerate(as_completed(futures), start=1):
            products.append(future.result())
            if index % 25 == 0 or index == len(urls):
                log.info("products %s/%s", index, len(urls))
    return products


def load_existing() -> dict[str, dict[str, Any]]:
    if not OUTPUT_FILE.exists():
        return {}
    try:
        data = json.loads(OUTPUT_FILE.read_text(encoding="utf-8"))
    except (ValueError, OSError):
        return {}
    return {book["id"]: book for book in data.get("books", []) if book.get("id")}


def merge_products(
    products: list[dict[str, Any]],
    existing: dict[str, dict[str, Any]],
) -> tuple[dict[str, dict[str, Any]], int, int]:
    """Upsert products, keeping earlier values when a page omits a field."""
    added = updated = 0
    current: dict[str, dict[str, Any]] = {}
    for product in products:
        book = {
            "id": product["id"],
            "isbn": product.get("isbn"),
            "title": product.get("title"),
            "author": product.get("author"),
            "publisher": product.get("publisher"),
            "pages": product.get("pages"),
            "genres": product.get("genres"),
        }
        if not book["id"]:
            continue
        old = existing.get(book["id"])
        if not book["title"]:
            if old:
                current[book["id"]] = old
            continue
        if old:
            for key in ("isbn", "title", "author", "publisher", "pages", "genres"):
                if not book.get(key) and old.get(key):
                    book[key] = old[key]
            updated += 1
        else:
            added += 1
        current[book["id"]] = book
    return current, added, updated


def main() -> int:
    run_time = datetime.now(timezone.utc).isoformat(timespec="seconds")
    log.info("starting Patrapath crawl: %s", SITE)

    urls = product_urls()
    if not urls:
        raise RuntimeError("Product sitemap returned no products; refusing to overwrite JSON")
    log.info("products in sitemap: %s", len(urls))

    products = crawl_all(urls)
    current, added, updated = merge_products(products, load_existing())
    if not current:
        raise RuntimeError("No usable products parsed; refusing to overwrite JSON")

    ordered = sorted(current.values(), key=lambda b: (b.get("title") or "").casefold())
    output = {
        "source": SITE,
        "last_synced_at": run_time,
        "total_books": len(ordered),
        "new_books_this_run": added,
        "updated_books_this_run": updated,
        "books": ordered,
    }

    temp_file = OUTPUT_FILE.with_suffix(OUTPUT_FILE.suffix + ".tmp")
    temp_file.write_text(json.dumps(output, ensure_ascii=False, indent=2), encoding="utf-8")
    temp_file.replace(OUTPUT_FILE)

    log.info("finished: new %s | updated %s | total %s | %s", added, updated, len(ordered), OUTPUT_FILE)
    return 0


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        raise SystemExit(main())
    except Exception:
        log.exception("crawler failed")
        raise SystemExit(1)
