# Ananda Publishers Daily Crawler

A Python crawler that reads the public catalogue of [anandapub.in](https://www.anandapub.in/) and saves a deduplicated catalogue to `ananda.json`.

The storefront is an Angular single-page app, so its HTML contains no book data. The app talks to a public JSON API at `https://apis.anandapub.in`, and this crawler uses the same endpoints:

- `POST /booklist` — paginated catalogue (title, ISBN, authors)
- `POST /bookdetails` — per-book details (page count, genre)

## Fields saved

Each book is saved with only these fields:

- ISBN (ISBN-10 or ISBN-13, checksum-validated)
- Title
- Author name (multiple authors are comma-separated)
- Publisher name (`Ananda Publishers`)
- Number of pages
- Genres

Each record also keeps an internal `id` (the API book id) so repeat runs update records instead of duplicating them.

Descriptions, prices and image URLs are never stored. Missing values stay `null` instead of being guessed.

## Run locally

```bash
python -m venv .venv
# Windows: .venv\Scripts\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
python crawler.py
pytest -q
```

A full run reads 34 catalogue pages (~3,400 books) and then one details request per book, so it takes a few minutes.

## Run every morning automatically (GitHub Actions)

The workflow in `.github/workflows/daily-crawl.yml`:

1. Push this folder's contents to a GitHub repository.
2. Ensure Actions are enabled and the workflow has permission to write repository contents (Settings → Actions → General → Workflow permissions → Read and write permissions).
3. Open Actions → Daily Ananda Publishers catalogue crawl → Run workflow to test it immediately.
4. The scheduled workflow runs daily at 09:10 India Standard Time (03:40 UTC).
5. Each successful run commits the updated `ananda.json` to the repository.

> If this folder stays inside a larger repository, GitHub will not see its workflow. Either push `ananda-crawler` as its own repository, or move `.github/workflows/daily-crawl.yml` to the repository root and add `working-directory: ananda-crawler` to the run and `git add` steps.

## Safety and reliability

- Uses only the public API the website itself calls.
- Retries temporary failures with exponential backoff.
- Refuses to overwrite the JSON when the API returns no usable books.
- Upserts by the API book id, keeping earlier values when the API omits a field.
- Writes through a temporary file so a crash cannot leave a half-written catalogue.

Please respect the website's terms and rate limits.
