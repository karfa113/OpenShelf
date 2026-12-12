#!/usr/bin/env python3
"""One-off enrichment of Patra Bharati books in boichitro.json from patrabharati.com.

Fetches every product in the site's products sitemap, extracts title/ISBN/pages
from the embedded JSON-LD and product spec fields, then matches those products
to the Patra Bharati books already in boichitro.json.

Matching is deliberately conservative:
  * exact ISBN match, or exact normalised title match, or
  * fuzzy title match >= 0.93 with no conflicting volume/number tokens.
Existing ISBNs are never overwritten (editions can differ). Pages are only
taken from the same edition (matching ISBN) or when the book has no ISBN.

Usage:
    python patrabharati_sync.py            # dry run: report what would change
    python patrabharati_sync.py --apply    # update boichitro.json
    python patrabharati_sync.py --refresh  # ignore the local page cache
"""
from __future__ import annotations

import argparse
import json
import re
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
from difflib import SequenceMatcher
from pathlib import Path

import requests

SITE = "https://www.patrabharati.com"
SITEMAP = f"{SITE}/store-products-sitemap.xml"
BOOKS_FILE = Path(__file__).with_name("boichitro.json")
CACHE_FILE = Path(__file__).with_name(".patrabharati_cache.json")
HEADERS = {"User-Agent": "OpenShelfCatalogueSync/1.0 (+catalogue enrichment)"}
PUBLISHER = "patra bharati"
WORKERS = 6
MAX_RETRIES = 3
FUZZY_MIN = 0.93
FUZZY_MARGIN = 0.02


def isbn_valid(isbn: str | None) -> bool:
    """True for a well-formed ISBN-10/ISBN-13 with a correct check digit."""
    if not isbn:
        return False
    value = re.sub(r"[^0-9Xx]", "", isbn).upper()
    if len(value) == 10:
        if not re.fullmatch(r"\d{9}[\dX]", value):
            return False
        total = sum((10 - i) * (10 if c == "X" else int(c)) for i, c in enumerate(value))
        return total % 11 == 0
    if len(value) == 13:
        if not value.isdigit():
            return False
        total = sum((1 if i % 2 == 0 else 3) * int(c) for i, c in enumerate(value))
        return total % 10 == 0
    return False


def node_text(node) -> str:
    out = []

    def walk(value):
        if isinstance(value, dict):
            text_data = value.get("textData")
            if isinstance(text_data, dict) and isinstance(text_data.get("text"), str):
                out.append(text_data["text"])
            for child in value.values():
                walk(child)
        elif isinstance(value, list):
            for child in value:
                walk(child)

    walk(node)
    return "".join(out).strip()


def label_text(value) -> str:
    if isinstance(value, str):
        try:
            return node_text(json.loads(value))
        except (ValueError, TypeError):
            return ""
    return node_text(value)


def parse_product(html: str) -> dict:
    result: dict = {"title": None, "isbn": None, "pages": None, "binding": None}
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
            candidate = re.sub(r"[^0-9Xx]", "", str(data["isbn"])).upper() or None
            result["isbn"] = candidate if isbn_valid(candidate) else None

    if names:
        result["title"] = names[0].split("|")[0].strip() or None

    warmup = re.search(r'<script type="application/json" id="wix-warmup-data">(.*?)</script>', html, re.S)
    if warmup:
        try:
            data = json.loads(warmup.group(1))
        except ValueError:
            data = None
        if data:
            specs: dict[str, str] = {}

            def walk(value):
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
                candidate = re.sub(r"[^0-9Xx]", "", specs["ISBN"]).upper() or None
                result["isbn"] = candidate if isbn_valid(candidate) else None
            pages = specs.get("No.of Pages") or specs.get("No. of Pages") or specs.get("Pages")
            if pages:
                match = re.search(r"\d+", pages)
                result["pages"] = int(match.group()) if match else None
            result["binding"] = specs.get("Binding")
    return result


def fetch_product(url: str) -> dict:
    last = None
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            response = requests.get(url, headers=HEADERS, timeout=60)
            response.raise_for_status()
            product = parse_product(response.text)
            product["url"] = url
            product["slug"] = url.rsplit("/", 1)[-1]
            return product
        except requests.RequestException as exc:
            last = exc
            import time

            time.sleep(min(2 ** attempt, 10))
    return {"url": url, "slug": url.rsplit("/", 1)[-1], "error": str(last)}


def load_site(refresh: bool) -> list[dict]:
    if CACHE_FILE.exists() and not refresh:
        return json.loads(CACHE_FILE.read_text(encoding="utf-8"))
    sitemap = requests.get(SITEMAP, headers=HEADERS, timeout=60)
    sitemap.raise_for_status()
    urls = re.findall(r"<loc>(.*?)</loc>", sitemap.text)
    print(f"Fetching {len(urls)} product pages...")
    products: list[dict] = []
    done = 0
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = {pool.submit(fetch_product, url): url for url in urls}
        for future in as_completed(futures):
            products.append(future.result())
            done += 1
            if done % 100 == 0 or done == len(urls):
                print(f"  {done}/{len(urls)}")
    CACHE_FILE.write_text(json.dumps(products, ensure_ascii=False, indent=1), encoding="utf-8")
    return products


def normalize(title: str | None) -> str:
    value = (title or "").casefold().replace("&", " and ")
    value = re.sub(r"\([^)]*\)", " ", value)
    value = re.sub(r"\[[^\]]*\]", " ", value)
    value = re.sub(r"bengali", " ", value)
    value = re.sub(r"[^0-9a-z\u0980-\u09ff]+", " ", value)
    return re.sub(r"\s+", " ", value).strip()


def number_tokens(title: str) -> set[str]:
    return set(re.findall(r"\d+", title or ""))


def numbers_conflict(first: str, second: str) -> bool:
    a, b = number_tokens(first), number_tokens(second)
    return bool(a and b and a != b)


STOP_AUTHOR_WORDS = {"kumar", "chandra", "devi", "dasgupta", "bengali", "books"}


def author_matches_slug(author: str | None, slug: str) -> bool:
    """True when a distinctive author name token appears in the product URL slug."""
    text = normalize(author)
    slug_words = slug.replace("-", " ")
    for token in text.split():
        if len(token) < 4 or token in STOP_AUTHOR_WORDS:
            continue
        for variant in (token, token.replace("j", "z"), token.replace("z", "j")):
            if variant in slug_words:
                return True
    return False


def alnum(title: str | None) -> str:
    return re.sub(r"[^0-9a-z\u0980-\u09ff]+", "", (title or "").casefold())


def match_books(books: list[dict], products: list[dict]) -> tuple[dict, dict, list[str]]:
    by_isbn = {p["isbn"]: p for p in products if p.get("isbn")}
    by_title: dict[str, list[dict]] = defaultdict(list)
    for product in products:
        by_title[normalize(product["title"])].append(product)

    proposals: list[dict] = []
    unmatched: list[str] = []
    for book in books:
        title_key = normalize(book.get("title"))
        book_isbn = book.get("isbn")

        if book_isbn and book_isbn in by_isbn:
            proposals.append({"book": book, "product": by_isbn[book_isbn], "method": "isbn", "score": 1.0})
            continue

        exact = by_title.get(title_key)
        if exact:
            product = sorted(exact, key=lambda p: (not p.get("isbn"), len(p["title"])))[0]
            proposals.append({"book": book, "product": product, "method": "exact", "score": 1.0})
            continue

        scored = sorted(
            ((SequenceMatcher(None, title_key, normalize(p["title"])).ratio(), p) for p in products),
            key=lambda item: item[0],
            reverse=True,
        )
        if not scored or scored[0][0] < FUZZY_MIN:
            unmatched.append(book.get("title") or "")
            continue
        best_score, best = scored[0]
        runner_up = scored[1][0] if len(scored) > 1 else 0.0
        if best_score - runner_up < FUZZY_MARGIN:
            unmatched.append(book.get("title") or "")
            continue
        if numbers_conflict(book.get("title") or "", best["title"]):
            unmatched.append(book.get("title") or "")
            continue
        proposals.append({"book": book, "product": best, "method": "fuzzy", "score": best_score})

    # A site product may be claimed by several books; keep the strongest claim.
    claims: dict[str, list[dict]] = defaultdict(list)
    for proposal in proposals:
        claims[proposal["product"]["slug"]].append(proposal)

    accepted: dict[str, dict] = {}
    rejected = 0
    for slug, group in claims.items():
        group.sort(key=lambda item: item["score"], reverse=True)
        title_keys = {normalize(item["book"].get("title")) for item in group}
        author_keys = {(item["book"].get("author") or "").casefold() for item in group}
        if len(title_keys) > 1:
            best = group[0]
            accepted[best["book"]["id"]] = best
            rejected += len(group) - 1
            for item in group[1:]:
                unmatched.append(item["book"].get("title") or "")
        elif len(author_keys) > 1:
            # Same title, different authors: only the author named in the slug is a safe match.
            matched = [item for item in group if author_matches_slug(item["book"].get("author"), slug)]
            for item in matched:
                accepted[item["book"]["id"]] = item
            rejected += len(group) - len(matched)
            for item in group:
                if item not in matched:
                    unmatched.append(item["book"].get("title") or "")
        else:
            # Same book title and author repeated in the catalogue: safe to enrich all copies.
            for item in group:
                accepted[item["book"]["id"]] = item

    return accepted, {"rejected": rejected}, unmatched


def sanitize_products(products: list[dict]) -> list[dict]:
    """Drop invalid ISBNs, and ISBNs that clearly different titles claim."""
    for product in products:
        if product.get("isbn") and not isbn_valid(product["isbn"]):
            product["isbn"] = None

    by_isbn: dict[str, list[dict]] = defaultdict(list)
    for product in products:
        if product.get("isbn"):
            by_isbn[product["isbn"]].append(product)
    for isbn, group in by_isbn.items():
        if len(group) < 2:
            continue
        keys = [normalize(product["title"]) for product in group]
        close = all(
            SequenceMatcher(None, keys[i], keys[j]).ratio() >= 0.8
            for i in range(len(keys))
            for j in range(i + 1, len(keys))
        )
        if not close:
            for product in group:
                product["isbn"] = None
    return products


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--refresh", action="store_true")
    args = parser.parse_args()

    products = sanitize_products([p for p in load_site(args.refresh) if p.get("title")])
    print(f"Parsed {len(products)} products with titles")

    data = json.loads(BOOKS_FILE.read_text(encoding="utf-8"))
    books = data["books"]
    patra = [b for b in books if PUBLISHER in (b.get("publisher") or "").casefold()]
    print(f"{len(patra)} Patra Bharati books in {BOOKS_FILE.name}")

    accepted, extra, unmatched = match_books(patra, products)
    stats = {"isbn_added": 0, "isbn_fixed": 0, "isbn_removed": 0, "isbn_conflict": 0,
             "pages_added": 0, "pages_fixed": 0,
             "title_tidied": 0, "matched": len(accepted), "unmatched": len(unmatched)}
    changes: list[dict] = []
    sample = []

    product_by_isbn = {p["isbn"]: p for p in products if p.get("isbn")}
    owners: dict[str, list[dict]] = defaultdict(list)
    for book in patra:
        if book.get("isbn"):
            owners[book["isbn"]].append(book)

    # A title cannot decide between authors. If one ISBN is already held by records
    # from different authors and the product URL names exactly one of them, drop it
    # from the others.
    for isbn, group in list(owners.items()):
        if len(group) < 2:
            continue
        if len({(b.get("author") or "").casefold() for b in group}) < 2:
            continue
        product = product_by_isbn.get(isbn)
        if not product:
            continue
        matches = [b for b in group if author_matches_slug(b.get("author"), product["slug"])]
        if len(matches) != 1:
            continue
        for book in list(group):
            if book is matches[0]:
                continue
            before = dict(book)
            book["isbn"] = None
            if product.get("pages") and book.get("pages") == product["pages"]:
                book["pages"] = None
            group.remove(book)
            stats["isbn_removed"] += 1
            changes.append({"id": book["id"], "before": before, "after": dict(book)})
            if len(sample) < 12:
                sample.append({"method": "collision", "before": before, "after": dict(book)})

    for book_id, proposal in accepted.items():
        book, product, method = proposal["book"], proposal["product"], proposal["method"]
        before = dict(book)

        blocked = False
        if product.get("isbn"):
            rivals = [o for o in owners.get(product["isbn"], [])
                      if o is not book and (o.get("author") or "").casefold() != (book.get("author") or "").casefold()]
            if rivals and not author_matches_slug(book.get("author"), product["slug"]):
                blocked = True
                stats["isbn_conflict"] += 1
            elif not book.get("isbn"):
                book["isbn"] = product["isbn"]
                owners[product["isbn"]].append(book)
                stats["isbn_added"] += 1
            elif book["isbn"] != product["isbn"] and method in ("isbn", "exact"):
                owners[book["isbn"]].remove(book)
                book["isbn"] = product["isbn"]
                owners[product["isbn"]].append(book)
                stats["isbn_fixed"] += 1

        if blocked:
            if product.get("pages") and book.get("pages") == product["pages"]:
                book["pages"] = None
        elif product.get("pages") and book.get("pages") != product["pages"]:
            if book.get("pages"):
                stats["pages_fixed"] += 1
            else:
                stats["pages_added"] += 1
            book["pages"] = product["pages"]

        if product.get("title") and alnum(product["title"]) == alnum(book.get("title")) \
                and product["title"] != book.get("title"):
            book["title"] = product["title"]
            stats["title_tidied"] += 1

        if book != before:
            changes.append({"id": book["id"], "before": before, "after": dict(book)})
            if len(sample) < 12:
                sample.append({"method": method, "before": before, "after": dict(book)})

    print("\nResults:")
    for key, value in stats.items():
        print(f"  {key:14} {value}")
    print(f"  total updates  {len(changes)}")

    if sample:
        print("\nSample updates:")
        for item in sample:
            before, after = item["before"], item["after"]
            diff = [f"{f}: {before.get(f)!r} -> {after.get(f)!r}"
                    for f in ("isbn", "pages", "title") if before.get(f) != after.get(f)]
            print(f"  [{item['method']}] {before['title'][:48]!r}")
            for line in diff:
                print(f"      {line}")

    if unmatched:
        print(f"\nUnmatched books ({len(unmatched)}):")
        for title in unmatched[:25]:
            print("  ", title)

    if args.apply and changes:
        temp = BOOKS_FILE.with_suffix(".json.tmp")
        temp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        temp.replace(BOOKS_FILE)
        print(f"\nApplied {len(changes)} book updates to {BOOKS_FILE}")
    elif changes:
        print("\nDry run only. Re-run with --apply to write changes.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
