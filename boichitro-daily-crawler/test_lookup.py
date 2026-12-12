import json

import lookup


def test_isbn_checksum():
    assert lookup.is_valid_isbn("9788199297562")
    assert lookup.is_valid_isbn("978-81-99297-56-2")
    assert lookup.is_valid_isbn("0306406152")
    assert not lookup.is_valid_isbn("9788199297563")
    assert not lookup.is_valid_isbn("12345")
    assert not lookup.is_valid_isbn(None)


def test_isbn_10_13_conversion_roundtrip():
    assert lookup.isbn13_from_10("0306406152") == "9780306406157"
    assert lookup.isbn10_from_13("9780306406157") == "0306406152"
    assert lookup.isbn10_from_13("9790306406157") is None
    assert lookup.isbn13_from_10("bad") is None


def test_isbn_variants_bridges_10_and_13():
    assert lookup.isbn_variants("0306406152") == {"0306406152", "9780306406157"}
    assert lookup.isbn_variants("978-0-306-40615-7") == {"0306406152", "9780306406157"}
    assert lookup.isbn_variants("not-an-isbn") == set()


def test_clean_isbn():
    assert lookup.clean_isbn(" 978-81-99297-56-2 ") == "9788199297562"
    assert lookup.clean_isbn(None) == ""


def make_catalogue(root, folder, name, books):
    path = root / folder
    path.mkdir(parents=True, exist_ok=True)
    (path / f"{name}.json").write_text(
        json.dumps({"books": books}, ensure_ascii=False), encoding="utf-8"
    )


def build_tree(tmp_path):
    make_catalogue(tmp_path, "ananda-crawler", "ananda", [
        {"id": "a1", "isbn": "9789372640328", "title": "ANANDA BOOK", "author": "A", "publisher": "Ananda Publishers",
         "pages": 100, "genres": ["Novel"]},
    ])
    make_catalogue(tmp_path, "patrapath-crawler", "patrapath", [
        {"id": "p1", "isbn": "9789394716056", "title": "PATRAPATH BOOK", "author": "P", "publisher": "Patrapath Prakashani",
         "pages": 200, "genres": ["Novel"]},
    ])
    make_catalogue(tmp_path, "boichitro-crawler", "boichitro", [
        {"id": "b1", "isbn": "9780306406157", "title": "BOICHITRO BOOK", "author": "B", "publisher": "Some Publisher",
         "pages": 300, "genres": ["Essay"]},
        {"id": "b2", "isbn": "9789372640328", "title": "ANANDA BOOK (duplicate in boichitro)", "author": "A",
         "publisher": "Ananda Publishers", "pages": 100, "genres": ["Novel"]},
    ])


def test_finds_in_publisher_folder_first(tmp_path):
    build_tree(tmp_path)
    result = lookup.lookup("978-93-7264-032-8", root=tmp_path)
    assert result["valid"]
    assert result["source"] == "ananda"
    assert result["matches"][0]["title"] == "ANANDA BOOK"


def test_falls_back_to_boichitro(tmp_path):
    build_tree(tmp_path)
    result = lookup.lookup("0306406152", root=tmp_path)
    assert result["source"] == "boichitro"
    assert result["matches"][0]["title"] == "BOICHITRO BOOK"


def test_isbn10_input_matches_isbn13_record(tmp_path):
    build_tree(tmp_path)
    result = lookup.lookup("0-306-40615-2", root=tmp_path)
    assert result["source"] == "boichitro"
    assert result["matches"][0]["id"] == "b1"


def test_unknown_isbn_returns_no_matches(tmp_path):
    build_tree(tmp_path)
    result = lookup.lookup("9788199297562", root=tmp_path)
    assert result["valid"]
    assert result["source"] is None
    assert result["matches"] == []


def test_invalid_isbn_is_reported(tmp_path):
    build_tree(tmp_path)
    result = lookup.lookup("9788199297563", root=tmp_path)
    assert not result["valid"]
    assert result["source"] is None
    assert "not a valid ISBN" in lookup.format_result(result)


def test_discover_sources_excludes_boichitro(tmp_path):
    build_tree(tmp_path)
    names = [name for name, _ in lookup.discover_sources(tmp_path)]
    assert names == ["ananda", "patrapath"]


def test_missing_catalogue_file_is_ignored(tmp_path):
    result = lookup.lookup("9780306406157", root=tmp_path)
    assert result["source"] is None
    assert result["matches"] == []


def test_format_result_lists_fields(tmp_path):
    build_tree(tmp_path)
    text = lookup.format_result(lookup.lookup("9789372640328", root=tmp_path))
    assert "Found in ananda: ANANDA BOOK" in text
    assert "Author:" in text
    assert "Pages:" in text
    assert "Genres:" in text
    assert "Novel" in text


def test_main_json_output(tmp_path, monkeypatch, capsys):
    build_tree(tmp_path)
    monkeypatch.setattr(lookup, "ROOT", tmp_path)
    code = lookup.main(["--json", "9789372640328"])
    out = json.loads(capsys.readouterr().out)
    assert code == 0
    assert out[0]["source"] == "ananda"


def test_main_returns_1_when_not_found(tmp_path, monkeypatch, capsys):
    build_tree(tmp_path)
    monkeypatch.setattr(lookup, "ROOT", tmp_path)
    code = lookup.main(["9788199297562"])
    assert code == 1
    assert "No book found" in capsys.readouterr().out
