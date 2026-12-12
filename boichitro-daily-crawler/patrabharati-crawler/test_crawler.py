import json

import crawler


def rich(text: str) -> str:
    return json.dumps({"nodes": [{"textData": {"text": text}}]})


def warmup_block(specs: dict[str, str]) -> str:
    items = [
        {"title": title, "description": rich(value)}
        for title, value in specs.items()
    ]
    payload = json.dumps({"warmup": {"specItems": items}})
    return f'<script type="application/json" id="wix-warmup-data">{payload}</script>'


def product_page(name: str, isbn: str | None = None, specs: dict[str, str] | None = None) -> str:
    ld = {"@context": "https://schema.org/", "@type": "Product", "name": name}
    if isbn:
        ld["isbn"] = isbn
    return (
        f'<script type="application/ld+json">{json.dumps(ld)}</script>'
        + warmup_block(specs or {})
    )


def test_isbn_valid():
    assert crawler.is_valid_isbn("9788199297562")
    assert crawler.is_valid_isbn("978-81-8374-478-2")
    assert crawler.is_valid_isbn("0306406152")
    assert crawler.is_valid_isbn("043942089X")
    assert not crawler.is_valid_isbn("9788180000000")
    assert not crawler.is_valid_isbn("9788190000001")
    assert not crawler.is_valid_isbn("12345")
    assert not crawler.is_valid_isbn(None)
    assert not crawler.is_valid_isbn("")


def test_normalize_isbn():
    assert crawler.normalize_isbn("ISBN 978-81-99297-56-2") == "9788199297562"
    assert crawler.normalize_isbn("8186986219") == "8186986219"
    assert crawler.normalize_isbn("9788180000000") is None
    assert crawler.normalize_isbn(None) is None


def test_parse_product_uses_json_ld_and_specs():
    html = product_page(
        "Achena Moner Goli | অচেনা মনের গলি",
        isbn="9788199297562",
        specs={"No.of Pages": "160", "Binding": "Hard Cover"},
    )
    book = crawler.parse_product(html)
    assert book == {"title": "Achena Moner Goli", "isbn": "9788199297562", "pages": 160}


def test_parse_product_falls_back_to_spec_isbn():
    html = product_page(
        "Aago Romanchakar",
        isbn="9788180000000",
        specs={"ISBN": "9788183744782", "No. of Pages": "152 pages"},
    )
    book = crawler.parse_product(html)
    assert book["isbn"] == "9788183744782"
    assert book["pages"] == 152


def test_parse_product_without_metadata():
    html = product_page("Banglay Gonoandolon | বাংলায় গণআন্দোলন")
    book = crawler.parse_product(html)
    assert book == {"title": "Banglay Gonoandolon", "isbn": None, "pages": None}


def test_category_links_keeps_first_display_name():
    html = """
    <a href="/category/romance">Romance</a>
    <a href="/category/romance?page=2">Romance</a>
    <a href="/category/romance">Second label</a>
    <a href="/product-page/foo">Foo</a>
    """
    assert crawler.category_links(html) == {"romance": "Romance"}


def test_next_page_url():
    html = '<link rel="next" href="https://www.patrabharati.com/category/romance?page=2"/>'
    assert crawler.next_page_url(html) == "https://www.patrabharati.com/category/romance?page=2"
    html_amp = '<link rel="next" href="https://x/category/romance?page=2&amp;sort=1"/>'
    assert crawler.next_page_url(html_amp) == "https://x/category/romance?page=2&sort=1"
    assert crawler.next_page_url("<html></html>") is None


def test_page_title_only_uses_site_suffix():
    html = "<title>Achena Moner Goli | Patra Bharati</title>"
    assert crawler.page_title(html) == "Achena Moner Goli"
    assert crawler.page_title("<html></html>") is None


def test_product_slugs_ignores_non_product_links():
    html = """
    <a href="/product-page/achena-moner-goli-bengali-novel">Book</a>
    <a href="/product-page/achena-moner-goli-bengali-novel?ref=1">Book</a>
    <a href="/category/romance">Romance</a>
    """
    assert crawler.product_slugs(html) == {"achena-moner-goli-bengali-novel"}


def test_build_book_matches_output_schema():
    product = {"id": "achena", "isbn": "9788199297562", "title": "Achena Moner Goli", "pages": 160}
    book = crawler.build_book(product, {"achena": ["Sathi Das"]}, {"achena": ["Romance", "Literary Fiction"]})
    assert book == {
        "id": "achena",
        "isbn": "9788199297562",
        "title": "Achena Moner Goli",
        "author": "Sathi Das",
        "publisher": "Patra Bharati",
        "pages": 160,
        "genres": ["Romance", "Literary Fiction"],
    }


def test_build_book_empty_lookups_become_none():
    product = {"id": "x", "isbn": None, "title": "X", "pages": None}
    book = crawler.build_book(product, {}, {})
    assert book["author"] is None
    assert book["genres"] is None


def test_merge_products_adds_new_books():
    products = [{"id": "a", "title": "A", "isbn": None, "pages": None}]
    current, added, updated = crawler.merge_products(products, {}, {}, {})
    assert added == 1 and updated == 0
    assert current["a"]["publisher"] == "Patra Bharati"


def test_merge_products_keeps_old_values_when_fields_are_missing():
    products = [{"id": "a", "title": "A", "isbn": None, "pages": None}]
    existing = {
        "a": {
            "id": "a",
            "isbn": "9788199297562",
            "title": "A",
            "author": "Someone",
            "publisher": "Patra Bharati",
            "pages": 160,
            "genres": ["Romance"],
        }
    }
    current, added, updated = crawler.merge_products(products, {}, {}, existing)
    assert added == 0 and updated == 1
    assert current["a"]["isbn"] == "9788199297562"
    assert current["a"]["pages"] == 160
    assert current["a"]["author"] == "Someone"
    assert current["a"]["genres"] == ["Romance"]


def test_merge_products_keeps_old_record_when_page_fails():
    products = [{"id": "a", "title": None, "isbn": None, "pages": None}]
    existing = {"a": {"id": "a", "title": "A", "isbn": None, "author": None,
                      "publisher": "Patra Bharati", "pages": None, "genres": None}}
    current, added, updated = crawler.merge_products(products, {}, {}, existing)
    assert current["a"]["title"] == "A"
    assert added == 0 and updated == 0


def test_merge_products_skips_records_without_id():
    products = [{"id": None, "title": "None", "isbn": None, "pages": None}]
    current, added, updated = crawler.merge_products(products, {}, {}, {})
    assert current == {}
    assert added == 0 and updated == 0

