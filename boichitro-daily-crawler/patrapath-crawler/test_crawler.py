import crawler


def test_isbn_valid():
    assert crawler.is_valid_isbn("978-93-94716-05-6")
    assert crawler.is_valid_isbn("0306406152")
    assert not crawler.is_valid_isbn("978-93-94716-05-7")
    assert not crawler.is_valid_isbn("12345")
    assert not crawler.is_valid_isbn(None)


def test_normalize_isbn():
    assert crawler.normalize_isbn("978-93-94716-05-6") == "9789394716056"
    assert crawler.normalize_isbn("9789394716057") is None
    assert crawler.normalize_isbn(None) is None


def test_english_only():
    assert crawler.english_only("AKHIL GHOSH | আখিল ঘোষ") == "AKHIL GHOSH"
    assert crawler.english_only(
        "ROBERT LOUIS STEVENSON | রবার্ট লুইস স্টিভেনসন ANGSHUMAN ROY (Translator) | অংশুমান রায় (অনুবাদক)"
    ) == "ROBERT LOUIS STEVENSON ANGSHUMAN ROY (Translator)"
    assert crawler.english_only("মনিরুল ইসলাম মল্লিক") is None
    assert crawler.english_only(None) is None


def test_author_from_highlights_falls_back_to_bengali():
    assert crawler.author_from_highlights("AKHIL GHOSH | আখিল ঘোষ") == "AKHIL GHOSH"
    assert crawler.author_from_highlights("মনিরুল ইসলাম মল্লিক") == "মনিরুল ইসলাম মল্লিক"
    assert crawler.author_from_highlights(None) is None


def test_title_from_h1_prefers_english():
    assert crawler.title_from_h1("PHIRE CHAAO DHARMARAJ | ফিরে চাও ধৰ্মরাজ") == "PHIRE CHAAO DHARMARAJ"
    assert crawler.title_from_h1("BARO BHOOTER GOPPO") == "BARO BHOOTER GOPPO"
    assert crawler.title_from_h1("বাংলা শিরোনাম | English Title") == "English Title"
    assert crawler.title_from_h1("শুধু বাংলা") == "শুধু বাংলা"
    assert crawler.title_from_h1(None) is None


def test_page_count():
    assert crawler.page_count("268") == 268
    assert crawler.page_count("268 pages") == 268
    assert crawler.page_count("0") is None
    assert crawler.page_count(None) is None


def test_parse_features_splits_genre_and_defaults_publisher():
    features = crawler.parse_features({
        "ISBN": "978-93-94716-05-6",
        "Pages": "268",
        "Brand": "Patrapath Prakashani",
        "Category": "Novel",
        "Genre": "Social / Political / Thriller",
    })
    assert features["isbn"] == "9789394716056"
    assert features["pages"] == 268
    assert features["publisher"] == "Patrapath Prakashani"
    assert features["genres"] == ["Novel", "Social", "Political", "Thriller"]

    empty = crawler.parse_features({})
    assert empty == {"isbn": None, "pages": None, "publisher": "Patrapath Prakashani", "genres": None}


def test_parse_features_dedupes_genres():
    features = crawler.parse_features({"Category": "Novel", "Genre": "Novel"})
    assert features["genres"] == ["Novel"]


PRODUCT_HTML = """
<html><body>
<h1>PHIRE CHAAO DHARMARAJ | ফিরে চাও ধৰ্মরাজ</h1>
<p class="product-highlights-title">Author</p>
<div class="product-highlights-list"><b>AKHIL GHOSH | আখিল ঘোষ</b></div>
<table>
  <tr><td class="features-table-name">Binding</td><td class="features-table-value">Hardcover</td></tr>
  <tr><td class="features-table-name">Pages</td><td class="features-table-value">268</td></tr>
  <tr><td class="features-table-name">ISBN</td><td class="features-table-value">978-93-94716-05-6</td></tr>
  <tr><td class="features-table-name">Brand</td><td class="features-table-value">Patrapath Prakashani</td></tr>
  <tr><td class="features-table-name">Category</td><td class="features-table-value">Novel</td></tr>
  <tr><td class="features-table-name">Genre</td><td class="features-table-value">Mythological</td></tr>
</table>
</body></html>
"""


def test_parse_product_reads_table_and_highlights():
    book = crawler.parse_product(PRODUCT_HTML)
    assert book == {
        "title": "PHIRE CHAAO DHARMARAJ",
        "author": "AKHIL GHOSH",
        "isbn": "9789394716056",
        "pages": 268,
        "publisher": "Patrapath Prakashani",
        "genres": ["Novel", "Mythological"],
    }


def test_parse_product_without_metadata():
    book = crawler.parse_product("<html><body><h1>BARO BHOOTER GOPPO</h1></body></html>")
    assert book["title"] == "BARO BHOOTER GOPPO"
    assert book["author"] is None
    assert book["isbn"] is None
    assert book["pages"] is None
    assert book["publisher"] == "Patrapath Prakashani"
    assert book["genres"] is None


def test_product_urls_reads_index_and_product_sitemaps(monkeypatch):
    class FakeResponse:
        def __init__(self, text):
            self.text = text

    pages = {
        "https://www.patrapath.com/sitemap.xml": (
            "<sitemapindex><sitemap><loc>https://www.patrapath.com/sitemap-pages.xml</loc></sitemap>"
            "<sitemap><loc>https://www.patrapath.com/sitemap-products-x-1.xml</loc></sitemap></sitemapindex>"
        ),
        "https://www.patrapath.com/sitemap-products-x-1.xml": (
            "<urlset><url><loc>https://www.patrapath.com/products/a</loc></url>"
            "<url><loc>https://www.patrapath.com/products/b</loc></url></urlset>"
        ),
    }
    monkeypatch.setattr(crawler, "get", lambda url, **kw: FakeResponse(pages[url]))
    assert crawler.product_urls() == [
        "https://www.patrapath.com/products/a",
        "https://www.patrapath.com/products/b",
    ]


def test_slug_from_url():
    assert crawler.slug_from_url("https://www.patrapath.com/products/raygunakar-2") == "raygunakar-2"
    assert crawler.slug_from_url("https://www.patrapath.com/products/x-SKU-0044/") == "x-SKU-0044"


def test_merge_products_keeps_old_values_and_counts():
    existing = {"a": {"id": "a", "isbn": "OLD", "title": "A", "author": "Old",
                      "publisher": "Patrapath Prakashani", "pages": 50, "genres": ["Old"]}}
    new = [{"id": "a", "isbn": None, "title": "A", "author": None,
            "publisher": "Patrapath Prakashani", "pages": None, "genres": None},
           {"id": "b", "isbn": None, "title": "B", "author": None,
            "publisher": "Patrapath Prakashani", "pages": None, "genres": None}]
    current, added, updated = crawler.merge_products(new, existing)
    assert added == 1 and updated == 1
    assert current["a"]["isbn"] == "OLD"
    assert current["a"]["pages"] == 50
    assert current["a"]["author"] == "Old"


def test_merge_products_keeps_old_record_when_page_failed():
    existing = {"a": {"id": "a", "title": "A", "isbn": None, "author": None,
                      "publisher": "Patrapath Prakashani", "pages": None, "genres": None}}
    current, added, updated = crawler.merge_products(
        [{"id": "a", "title": None}], existing
    )
    assert current["a"]["title"] == "A"
    assert added == 0 and updated == 0


def test_load_existing_handles_missing_and_bad_json(tmp_path, monkeypatch):
    monkeypatch.setattr(crawler, "OUTPUT_FILE", tmp_path / "none.json")
    assert crawler.load_existing() == {}

    bad = tmp_path / "bad.json"
    bad.write_text("{not json", encoding="utf-8")
    monkeypatch.setattr(crawler, "OUTPUT_FILE", bad)
    assert crawler.load_existing() == {}

    good = tmp_path / "good.json"
    good.write_text('{"books": [{"id": "a", "title": "A"}]}', encoding="utf-8")
    monkeypatch.setattr(crawler, "OUTPUT_FILE", good)
    assert crawler.load_existing() == {"a": {"id": "a", "title": "A"}}
