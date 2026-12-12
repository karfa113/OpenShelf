#!/usr/bin/env python3
"""Crawl the public Patra Bharati store into a minimal catalogue file.

The store is a Wix site, so there is no product API to call. This crawler:

1. reads every product URL from ``store-products-sitemap.xml``;
2. reads the author directory at ``/authors`` and every author/genre category
   page to learn who wrote each book and which genres it belongs to;
3. visits every product page and extracts ISBN and page count from the
   embedded JSON-LD and product spec fields;
4. writes ``patrabharati.json`` next to this file.

Fields saved per book (same shape as the Boichitro crawler):
ISBN, Title, Author, Publisher, Pages, Genres, plus an internal ``id``.
Descriptions and image URLs are never stored.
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

SITE = "https://www.patrabharati.com"
PRODUCT_SITEMAP = f"{SITE}/store-products-sitemap.xml"
CATEGORY_SITEMAP = f"{SITE}/store-categories-sitemap.xml"
AUTHORS_PAGE = f"{SITE}/authors"
OUTPUT_FILE = Path(__file__).with_name("patrabharati.json")

PUBLISHER = "Patra Bharati"
HEADERS = {
    "User-Agent": "PatraBharatiCatalogueBot/1.0 (+personal catalogue sync; contact: site owner)",
    "Accept-Language": "en-IN,en;q=0.9",
}
WORKERS = 6
MAX_RETRIES = 3
REQUEST_TIMEOUT = 60
PAGE_SLEEP = 0.0
MAX_CATEGORY_PAGES = 60

# Navigation categories that are collections rather than genres.
NON_GENRE_CATEGORIES = {"all-products", "new-releases", "popular-collections"}
# Categories in the sitemap that are editorial collections, not authors.
NON_AUTHOR_CATEGORIES = {"bestsellers", "ramayan", "sadhana"}

log = logging.getLogger("patra")

_thread_local = threading.local()


def _session() -> requests.Session:
    session = getattr(_thread_local, "session", None)
    if session is None:
        session = requests.Session()
        session.headers.update(HEADERS)
        _thread_local.session = session
    return session


def get(url: str, *, attempts: int = MAX_RETRIES) -> requests.Response:
    """GET with retries and backoff."""
    last: Exception | None = None
    for attempt in range(attempts):
        try:
            response = _session().get(url, timeout=REQUEST_TIMEOUT)
            response.raise_for_status()
            if PAGE_SLEEP:
                time.sleep(PAGE_SLEEP)
            return response
        except requests.RequestException as exc:  # pragma: no cover - network
            last = exc
            if attempt + 1 < attempts:
                time.sleep(min(2 ** attempt, 15))
    assert last is not None
    raise last


def clean_text(value: Any) -> str | None:
    if value is None:
        return None
    text = re.sub(r"\s+", " ", str(value)).strip()
    return text or None


# --------------------------------------------------------------------------- #
# ISBN handling
# --------------------------------------------------------------------------- #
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


# --------------------------------------------------------------------------- #
# Product page parsing
# --------------------------------------------------------------------------- #
def node_text(node: Any) -> str:
    """Join every textData.text fragment inside a Wix rich-text node."""
    parts: list[str] = []

    def walk(value: Any) -> None:
        if isinstance(value, dict):
            text_data = value.get("textData")
            if isinstance(text_data, dict) and isinstance(text_data.get("text"), str):
                parts.append(text_data["text"])
            for child in value.values():
                walk(child)
        elif isinstance(value, list):
            for child in value:
                walk(child)

    walk(node)
    return clean_text("".join(parts)) or ""


def label_text(value: Any) -> str:
    if isinstance(value, str):
        try:
            return node_text(json.loads(value))
        except (ValueError, TypeError):
            return ""
    return node_text(value)


def parse_product(html: str) -> dict[str, Any]:
    """Extract title, ISBN and page count from a product page."""
    result: dict[str, Any] = {"title": None, "isbn": None, "pages": None}
    names: list[str] = []

    for block in re.findall(r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>', html, re.S):
        try:
            data = json.loads(block)
        except ValueError:
            continue
        if not isinstance(data, dict) or data.get("@type") != "Product":
            continue
        if data.get("name"):
            names.append(str(data["name"]))
        if data.get("isbn") and not result["isbn"]:
            result["isbn"] = normalize_isbn(data["isbn"])

    if names:
        # The first product name is "English Title | Bengali Title".
        result["title"] = clean_text(names[0].split("|")[0])

    warmup = re.search(r'<script type="application/json" id="wix-warmup-data">(.*?)</script>', html, re.S)
    if warmup:
        try:
            data = json.loads(warmup.group(1))
        except ValueError:
            data = None
        if data:
            specs: dict[str, str] = {}

            def walk(value: Any) -> None:
                if isinstance(value, dict):
                    title = value.get("title")
                    if isinstance(title, str) and ("content" in value or "description" in value):
                        raw = value["content"] if "content" in value else value["description"]
                        text = label_text(raw)
                        if text:
                            specs.setdefault(title, text)
                    for child in value.values():
                        walk(child)
                elif isinstance(value, list):
                    for child in value:
                        walk(child)

            walk(data)
            if not result["isbn"] and specs.get("ISBN"):
                result["isbn"] = normalize_isbn(specs["ISBN"])
            pages = (
                specs.get("No.of Pages")
                or specs.get("No. of Pages")
                or specs.get("Pages")
                or specs.get("Page Count")
            )
            if pages:
                digits = re.search(r"\d+", pages)
                if digits:
                    result["pages"] = int(digits.group())

    return result


# --------------------------------------------------------------------------- #
# Category / author discovery
# --------------------------------------------------------------------------- #
def category_links(html: str) -> dict[str, str]:
    """Map category slug -> display name for every /category/ anchor in a page."""
    soup = BeautifulSoup(html, "html.parser")
    found: dict[str, str] = {}
    for anchor in soup.find_all("a", href=True):
        href = anchor["href"]
        if "/category/" not in href:
            continue
        slug = href.split("/category/", 1)[1].split("?", 1)[0].split("#", 1)[0].strip("/")
        name = clean_text(anchor.get_text(" ", strip=True))
        if slug and name and slug not in found:
            found[slug] = name
    return found


def next_page_url(html: str) -> str | None:
    match = re.search(r'<link[^>]+rel="next"[^>]+href="([^"]+)"', html, re.I)
    if match:
        return match.group(1).replace("&amp;", "&")
    match = re.search(r'<a[^>]+href="([^"]*\?page=\d+[^"]*)"[^>]*rel="next"', html, re.I)
    return match.group(1).replace("&amp;", "&") if match else None


def page_title(html: str) -> str | None:
    match = re.search(r"<title[^>]*>(.*?)</title>", html, re.S | re.I)
    if not match:
        return None
    title = clean_text(BeautifulSoup(match.group(1), "html.parser").get_text(" ", strip=True))
    if not title:
        return None
    return clean_text(title.split("|", 1)[0])


def product_slugs(html: str) -> set[str]:
    soup = BeautifulSoup(html, "html.parser")
    slugs = set()
    for anchor in soup.find_all("a", href=True):
        if "/product-page/" in anchor["href"]:
            slug = anchor["href"].split("/product-page/", 1)[1].split("?", 1)[0].split("#", 1)[0].strip("/")
            if slug:
                slugs.add(slug)
    return slugs


def crawl_category(slug: str) -> tuple[str, set[str], str | None]:
    """Return (slug, product slugs, display name) for one category."""
    url = f"{SITE}/category/{slug}"
    products: set[str] = set()
    name: str | None = None
    seen_pages: set[str] = set()
    for _ in range(MAX_CATEGORY_PAGES):
        if not url or url in seen_pages:
            break
        seen_pages.add(url)
        try:
            response = get(url)
        except requests.RequestException:
            break
        html = response.text
        if name is None:
            name = page_title(html)
        products.update(product_slugs(html))
        url = next_page_url(html)
    if not name:
        name = slug.replace("-", " ").title()
    return slug, products, name


def sitemap_locations(url: str) -> list[str]:
    xml = get(url).text
    return [loc.strip() for loc in re.findall(r"<loc>(.*?)</loc>", xml) if loc.strip()]


def slug_from_url(url: str) -> str:
    return urlparse(url).path.rstrip("/").rsplit("/", 1)[-1]


def load_taxonomy(product_urls: list[str]) -> tuple[dict[str, list[str]], dict[str, list[str]]]:
    """Build product -> authors and product -> genres maps.

    The site's navigation lists genre categories on every page; anything linked
    from /authors is an author category.
    """
    # One product page is enough to learn the navigation category set.
    nav_html = get(product_urls[0]).text
    nav = category_links(nav_html)

    authors_html = get(AUTHORS_PAGE).text
    author_categories = {
        slug: name for slug, name in category_links(authors_html).items() if slug not in nav
    }

    all_slugs = {slug_from_url(url) for url in sitemap_locations(CATEGORY_SITEMAP)}
    extra_authors = all_slugs - nav.keys() - author_categories.keys() - NON_AUTHOR_CATEGORIES

    genre_slugs = {slug: name for slug, name in nav.items() if slug not in NON_GENRE_CATEGORIES}
    genre_order = list(genre_slugs)

    log.info(
        "taxonomy: %s authors, %s extra author pages, %s genres",
        len(author_categories),
        len(extra_authors),
        len(genre_slugs),
    )

    tasks = list(author_categories) + list(extra_authors) + list(genre_slugs)
    results: dict[str, tuple[set[str], str | None]] = {}
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = {pool.submit(crawl_category, slug): slug for slug in tasks}
        for future in as_completed(futures):
            slug, products, name = future.result()
            results[slug] = (products, name)

    authors: dict[str, list[str]] = {}
    for slug, display in author_categories.items():
        for product in results.get(slug, (set(), None))[0]:
            authors.setdefault(product, []).append(display)
    for slug in extra_authors:
        products, scraped = results.get(slug, (set(), None))
        display = scraped or slug.replace("-", " ").title()
        for product in products:
            authors.setdefault(product, []).append(display)

    genres: dict[str, list[str]] = {}
    for slug in genre_order:
        products, _ = results.get(slug, (set(), None))
        for product in products:
            genres.setdefault(product, []).append(genre_slugs[slug])

    for mapping in (authors, genres):
        for product, values in mapping.items():
            mapping[product] = list(dict.fromkeys(values))
    return authors, genres


# --------------------------------------------------------------------------- #
# Product crawl
# --------------------------------------------------------------------------- #
def crawl_product(url: str) -> dict[str, Any]:
    slug = slug_from_url(url)
    try:
        product = parse_product(get(url).text)
    except requests.RequestException as exc:  # pragma: no cover - network
        log.warning("failed %s: %s", slug, exc)
        product = {"title": None, "isbn": None, "pages": None}
    product["id"] = slug
    product["url"] = url
    return product


def crawl_all(product_urls: list[str]) -> list[dict[str, Any]]:
    products: list[dict[str, Any]] = []
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = {pool.submit(crawl_product, url): url for url in product_urls}
        for index, future in enumerate(as_completed(futures), start=1):
            products.append(future.result())
            if index % 100 == 0 or index == len(product_urls):
                log.info("products %s/%s", index, len(product_urls))
    return products


def build_book(
    product: dict[str, Any],
    authors: dict[str, list[str]],
    genres: dict[str, list[str]],
) -> dict[str, Any]:
    slug = product["id"]
    return {
        "id": slug,
        "isbn": product.get("isbn"),
        "title": product.get("title"),
        "author": ", ".join(authors.get(slug, [])) or None,
        "publisher": PUBLISHER,
        "pages": product.get("pages"),
        "genres": genres.get(slug, []) or None,
    }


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
    authors: dict[str, list[str]],
    genres: dict[str, list[str]],
    existing: dict[str, dict[str, Any]],
) -> tuple[dict[str, dict[str, Any]], int, int]:
    """Upsert parsed products into the previous catalogue.

    Keeps earlier values when a page omits a field, and keeps the previous
    record untouched when a page failed to load this run.
    """
    added = updated = 0
    current: dict[str, dict[str, Any]] = {}
    for product in products:
        book = build_book(product, authors, genres)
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
    log.info("starting Patra Bharati crawl: %s", SITE)

    product_urls = sitemap_locations(PRODUCT_SITEMAP)
    if not product_urls:
        raise RuntimeError("Product sitemap returned no products; refusing to overwrite JSON")
    log.info("products in sitemap: %s", len(product_urls))

    authors, genres = load_taxonomy(product_urls)
    products = crawl_all(product_urls)

    existing = load_existing()
    current, added, updated = merge_products(products, authors, genres, existing)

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

    log.info(
        "finished: new %s | updated %s | total %s | %s",
        added,
        updated,
        len(ordered),
        OUTPUT_FILE,
    )
    return 0


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        raise SystemExit(main())
    except Exception:
        log.exception("crawler failed")
        raise SystemExit(1)
