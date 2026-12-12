#!/usr/bin/env python3
"""Crawl the public Ananda Publishers catalogue into a minimal JSON file.

anandapub.in is an Angular single-page app, so its HTML contains no product
links or book data. The app itself talks to a public JSON API at
``https://apis.anandapub.in``, and this crawler uses the same endpoints:

* ``POST /booklist``   - paginated catalogue (title, ISBN, authors)
* ``POST /bookdetails`` - per-book details (page count, genre)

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
from typing import Any, Callable

import requests

API = "https://apis.anandapub.in"
LIST_PATH = "/booklist"
DETAILS_PATH = "/bookdetails"
SITE = "https://www.anandapub.in"
OUTPUT_FILE = Path(__file__).with_name("ananda.json")

PUBLISHER = "Ananda Publishers"
COMPANY = "1"
PAGE_SIZE = 100
MAX_PAGES = 500
WORKERS = 8
MAX_RETRIES = 3
REQUEST_TIMEOUT = 60

HEADERS = {
    "User-Agent": "AnandaCatalogueBot/1.0 (+personal catalogue sync; contact: site owner)",
    "Origin": SITE,
    "Referer": f"{SITE}/",
}

log = logging.getLogger("ananda")
_thread_local = threading.local()


def _session() -> requests.Session:
    session = getattr(_thread_local, "session", None)
    if session is None:
        session = requests.Session()
        session.headers.update(HEADERS)
        _thread_local.session = session
    return session


def post(path: str, fields: dict[str, str], *, attempts: int = MAX_RETRIES) -> dict[str, Any]:
    """POST multipart fields to the API and return the decoded JSON."""
    last: Exception | None = None
    for attempt in range(attempts):
        try:
            response = _session().post(
                API + path,
                files={key: (None, value) for key, value in fields.items()},
                timeout=REQUEST_TIMEOUT,
            )
            response.raise_for_status()
            payload = response.json()
            if not isinstance(payload, dict):
                raise ValueError(f"unexpected response type: {type(payload).__name__}")
            return payload
        except (requests.RequestException, ValueError) as exc:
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


def author_names(raw: Any) -> str | None:
    """Join the API's ``bookauthor`` list into one display string."""
    if not raw:
        return None
    if isinstance(raw, str):
        return clean_text(raw)
    names: list[str] = []
    if isinstance(raw, dict):
        raw = [raw]
    if isinstance(raw, list):
        for item in raw:
            if isinstance(item, dict):
                name = clean_text(item.get("authorname") or item.get("name"))
            else:
                name = clean_text(item)
            if name and name not in names:
                names.append(name)
    return ", ".join(names) or None


def page_count(raw: Any) -> int | None:
    if raw is None:
        return None
    match = re.search(r"\d+", str(raw))
    if not match:
        return None
    value = int(match.group())
    return value if value > 0 else None


def genres(raw: Any) -> list[str] | None:
    if not raw:
        return None
    values = raw if isinstance(raw, list) else [raw]
    out: list[str] = []
    for value in values:
        text = clean_text(value)
        if text and text not in out:
            out.append(text)
    return out or None


def build_book(row: dict[str, Any], details: dict[str, Any] | None = None) -> dict[str, Any]:
    """Merge a catalogue row with its details page into the minimal schema."""
    details = details or {}
    return {
        "id": str(row.get("id") or details.get("id") or ""),
        "isbn": normalize_isbn(details.get("isbn")) or normalize_isbn(row.get("isbn")),
        "title": clean_text(details.get("title")) or clean_text(row.get("title")),
        "author": author_names(details.get("bookauthor")) or author_names(row.get("bookauthor")),
        "publisher": PUBLISHER,
        "pages": page_count(details.get("pages")) or page_count(row.get("pages")),
        "genres": genres(details.get("genre")),
    }


# --------------------------------------------------------------------------- #
# Crawling
# --------------------------------------------------------------------------- #
Post = Callable[[str, dict[str, str]], dict[str, Any]]


def fetch_catalogue(post: Post = post) -> list[dict[str, Any]]:
    """Read every page of /booklist."""
    rows: list[dict[str, Any]] = []
    for page in range(MAX_PAGES):
        payload = post(LIST_PATH, {
            "company": COMPANY,
            "deviceid": "0",
            "pushtoken": "0",
            "category": "0",
            "search": "",
            "page": str(page),
            "pagesize": str(PAGE_SIZE),
        })
        books = payload.get("books") or []
        if not books:
            break
        rows.extend(books)
        if len(books) < PAGE_SIZE:
            break
        log.info("catalogue page %s: %s books", page, len(rows))
    return rows


def fetch_details(book_id: str, post: Post = post) -> dict[str, Any]:
    try:
        payload = post(DETAILS_PATH, {"company": COMPANY, "bookid": book_id})
    except requests.RequestException as exc:  # pragma: no cover - network
        log.warning("details failed for %s: %s", book_id, exc)
        return {}
    details = payload.get("bookdetails")
    if isinstance(details, list):
        details = details[0] if details else {}
    return details if isinstance(details, dict) else {}


def crawl(post: Post = post) -> list[dict[str, Any]]:
    rows = fetch_catalogue(post)
    log.info("catalogue rows: %s", len(rows))

    details: dict[str, dict[str, Any]] = {}
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = {pool.submit(fetch_details, str(row.get("id")), post): str(row.get("id")) for row in rows}
        for index, future in enumerate(as_completed(futures), start=1):
            book_id = futures[future]
            details[book_id] = future.result()
            if index % 250 == 0 or index == len(futures):
                log.info("details %s/%s", index, len(futures))

    books = [build_book(row, details.get(str(row.get("id")))) for row in rows]
    return [book for book in books if book["id"] and book["title"]]


def load_existing() -> dict[str, dict[str, Any]]:
    if not OUTPUT_FILE.exists():
        return {}
    try:
        data = json.loads(OUTPUT_FILE.read_text(encoding="utf-8"))
    except (ValueError, OSError):
        return {}
    return {book["id"]: book for book in data.get("books", []) if book.get("id")}


def merge_books(books: list[dict[str, Any]], existing: dict[str, dict[str, Any]]) -> tuple[dict[str, dict[str, Any]], int, int]:
    """Upsert new books, keeping earlier values when the API omits a field."""
    added = updated = 0
    current: dict[str, dict[str, Any]] = {}
    for book in books:
        old = existing.get(book["id"])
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
    log.info("starting Ananda Publishers crawl: %s", API)

    books = crawl()
    if not books:
        raise RuntimeError("The API returned no usable books; refusing to overwrite JSON")

    current, added, updated = merge_books(books, load_existing())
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
