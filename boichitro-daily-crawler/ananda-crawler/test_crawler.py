import crawler


def test_isbn_valid():
    assert crawler.is_valid_isbn("9789372640328")
    assert crawler.is_valid_isbn("0306406152")
    assert not crawler.is_valid_isbn("9789372640329")
    assert not crawler.is_valid_isbn("12345")
    assert not crawler.is_valid_isbn(None)


def test_normalize_isbn():
    assert crawler.normalize_isbn("978-93-7264-032-8") == "9789372640328"
    assert crawler.normalize_isbn("9789372640329") is None
    assert crawler.normalize_isbn(None) is None


def test_author_names():
    assert crawler.author_names([{"authorname": "Imdadul Haq Milan"}]) == "Imdadul Haq Milan"
    assert crawler.author_names(
        [{"authorname": "A"}, {"authorname": "B"}, {"authorname": "A"}]
    ) == "A, B"
    assert crawler.author_names([]) is None
    assert crawler.author_names(None) is None
    assert crawler.author_names("Solo Author") == "Solo Author"


def test_page_count():
    assert crawler.page_count(360) == 360
    assert crawler.page_count("422 pages") == 422
    assert crawler.page_count(0) is None
    assert crawler.page_count(None) is None


def test_genres():
    assert crawler.genres("Upanyas") == ["Upanyas"]
    assert crawler.genres(["Kabita", "Kabita", " Galpa "]) == ["Kabita", "Galpa"]
    assert crawler.genres(None) is None
    assert crawler.genres("") is None


def test_build_book_merges_row_and_details():
    row = {
        "id": 5964,
        "title": "Gaodiya",
        "isbn": "9789372640328",
        "bookauthor": [{"authorname": "Imdadul Haq Milan"}],
        "pages": 0,
    }
    details = {
        "id": 5964,
        "title": "Gaodiya",
        "isbn": "9789372640328",
        "pages": 360,
        "genre": "Upanyas",
        "bookauthor": [{"authorname": "Imdadul Haq Milan"}],
    }
    book = crawler.build_book(row, details)
    assert book == {
        "id": "5964",
        "isbn": "9789372640328",
        "title": "Gaodiya",
        "author": "Imdadul Haq Milan",
        "publisher": "Ananda Publishers",
        "pages": 360,
        "genres": ["Upanyas"],
    }


def test_build_book_falls_back_to_row_when_details_missing():
    row = {
        "id": 1,
        "title": "Only Row",
        "isbn": "9788177565768",
        "bookauthor": [{"authorname": "Someone"}],
    }
    book = crawler.build_book(row, {})
    assert book["title"] == "Only Row"
    assert book["author"] == "Someone"
    assert book["pages"] is None
    assert book["genres"] is None


def test_fetch_catalogue_paginates_until_short_page():
    pages = {
        "0": [{"id": 1}, {"id": 2}],
        "1": [{"id": 3}],
    }
    calls = []

    def fake_post(path, fields):
        assert path == crawler.LIST_PATH
        calls.append(fields["page"])
        return {"books": pages.get(fields["page"], [])}

    original = crawler.PAGE_SIZE
    crawler.PAGE_SIZE = 2
    try:
        rows = crawler.fetch_catalogue(fake_post)
    finally:
        crawler.PAGE_SIZE = original
    assert [row["id"] for row in rows] == [1, 2, 3]
    assert calls == ["0", "1"]


def test_fetch_details_handles_list_and_missing():
    def fake_post(path, fields):
        assert path == crawler.DETAILS_PATH
        return {"bookdetails": [{"id": 1, "pages": 10}]}

    assert crawler.fetch_details("1", fake_post) == {"id": 1, "pages": 10}

    def empty_post(path, fields):
        return {"status": False}

    assert crawler.fetch_details("2", empty_post) == {}


def test_crawl_builds_minimal_books():
    def fake_post(path, fields):
        if path == crawler.LIST_PATH:
            if fields["page"] != "0":
                return {"books": []}
            return {"books": [
                {"id": 1, "title": "A", "isbn": "9788177565768",
                 "bookauthor": [{"authorname": "X"}]},
                {"id": 2, "title": None, "isbn": None, "bookauthor": None},
            ]}
        return {"bookdetails": {"pages": 100, "genre": "Upanyas"}}

    books = crawler.crawl(fake_post)
    assert len(books) == 1
    assert books[0]["id"] == "1"
    assert books[0]["pages"] == 100
    assert books[0]["genres"] == ["Upanyas"]


def test_merge_books_keeps_old_values_and_counts():
    existing = {"1": {"id": "1", "isbn": "OLD", "title": "A", "author": "Old",
                      "publisher": "Ananda Publishers", "pages": 50, "genres": ["Old"]}}
    new = [{"id": "1", "isbn": None, "title": "A", "author": None, "publisher": "Ananda Publishers",
            "pages": None, "genres": None},
           {"id": "2", "isbn": None, "title": "B", "author": None, "publisher": "Ananda Publishers",
            "pages": None, "genres": None}]
    current, added, updated = crawler.merge_books(new, existing)
    assert added == 1 and updated == 1
    assert current["1"]["isbn"] == "OLD"
    assert current["1"]["pages"] == 50
    assert current["1"]["author"] == "Old"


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
