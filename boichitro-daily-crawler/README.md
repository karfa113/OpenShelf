# Publisher catalogue crawlers

Self-contained crawlers for Bengali book publishers. Each publisher lives in its own folder with its own crawler, tests, README, requirements and GitHub Actions workflow.

| Folder | Output | Source |
|---|---|---|
| `boichitro-crawler/` | `boichitro.json` | [boichitro.in](https://boichitro.in) WooCommerce Store API |
| `patrabharati-crawler/` | `patrabharati.json` | [patrabharati.com](https://www.patrabharati.com) storefront |
| `ananda-crawler/` | `ananda.json` | [anandapub.in](https://www.anandapub.in) public JSON API |
| `patrapath-crawler/` | `patrapath.json` | [patrapath.com](https://www.patrapath.com) storefront |

Every crawler produces the same per-book schema: `id`, `isbn`, `title`, `author`, `publisher`, `pages`, `genres`.

See each folder's `README.md` for how to run that crawler. Each folder is its own project, so run its tests from inside that folder.

## ISBN lookup

`lookup.py` searches an ISBN across the catalogues: the individual publisher folders first (any `<name>-crawler/<name>.json`), then the aggregated Boichitro catalogue as a fallback.

```bash
python lookup.py 9788199297562
python lookup.py 978-81-99297-56-2 9789372640328
python lookup.py --json 9788199297562
python lookup.py            # prompts for an ISBN
```

- ISBN-10 and ISBN-13 forms of the same book are treated as equal.
- The first catalogue containing the ISBN wins; the source name is printed with the book.
- Invalid ISBNs (bad checksum) are reported instead of searched.
- Exit code is 0 when at least one ISBN was found, 1 otherwise.

New publisher folders are picked up automatically as soon as they contain `<name>-crawler/<name>.json` - no configuration needed.

## Sync into the app assets

The Flutter app bundles these catalogues from `assets/catalogues/`. After running any crawler, copy the fresh JSON across:

```bash
python boichitro-daily-crawler/sync_assets.py
```

It copies every `<name>-crawler/<name>.json` to `assets/catalogues/<name>.json` (skipping caches and unchanged files). The daily GitHub Actions workflow runs it automatically after crawling.

Run its tests from the repository root:

```bash
pytest -q test_lookup.py
```
