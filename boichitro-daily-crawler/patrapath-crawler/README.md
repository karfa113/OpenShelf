# Patrapath Daily Crawler

A Python crawler that reads the public [patrapath.com](https://www.patrapath.com/) storefront of Patrapath Prakashani and saves a deduplicated catalogue to `patrapath.json`.

The site is a Next.js store, so product URLs come from its sitemap and each product page is server-rendered HTML.

## Fields saved

Each book is saved with only these fields:

- ISBN (ISBN-10 or ISBN-13, checksum-validated)
- Title (English half of the bilingual heading)
- Author name (English part of the author line; Bengali kept when there is no English)
- Publisher name (`Patrapath Prakashani`)
- Number of pages
- Genres (Category and Genre specifications, split on `/`)

Each record also keeps an internal `id` (the product slug) so repeat runs update records instead of duplicating them.

Descriptions, prices and image URLs are never stored. Missing values stay `null` instead of being guessed.

## How it works

1. `sitemap.xml` is read for the product sitemap, which currently lists 80 products.
2. Each product page is parsed with BeautifulSoup:
   - the `h1` gives the title,
   - the specifications table gives ISBN, Pages, Brand, Category and Genre,
   - the "Author" highlights block gives the author.
3. ISBNs must pass the ISBN-10/ISBN-13 checksum.
4. Records are merged with the previous JSON (earlier values survive when a page omits a field) and written atomically.

## Run locally

```bash
python -m venv .venv
# Windows: .venv\Scripts\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
python crawler.py
pytest -q
```

## Run every morning automatically (GitHub Actions)

The workflow in `.github/workflows/daily-crawl.yml`:

1. Push this folder's contents to a GitHub repository.
2. Ensure Actions are enabled and the workflow has permission to write repository contents (Settings → Actions → General → Workflow permissions → Read and write permissions).
3. Open Actions → Daily Patrapath catalogue crawl → Run workflow to test it immediately.
4. The scheduled workflow runs daily at 09:40 India Standard Time (04:10 UTC).
5. Each successful run commits the updated `patrapath.json` to the repository.

> If this folder stays inside a larger repository, GitHub will not see its workflow. Either push `patrapath-crawler` as its own repository, or move `.github/workflows/daily-crawl.yml` to the repository root and add `working-directory: patrapath-crawler` to the run and `git add` steps.

## Safety and reliability

- Reads only publicly accessible pages listed in the sitemap.
- Uses a bounded thread pool and retries temporary failures with backoff.
- Refuses to overwrite the JSON when the sitemap or the parsed catalogue is empty.
- Upserts by product slug and keeps earlier values when a page omits a field.
- Writes through a temporary file so a crash cannot leave a half-written catalogue.

Please respect the website's terms and rate limits.
