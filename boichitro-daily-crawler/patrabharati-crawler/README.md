# Patra Bharati Daily Crawler

A Python crawler that reads the public [patrabharati.com](https://www.patrabharati.com/) store and saves a deduplicated catalogue to `patrabharati.json`.

The site is a Wix storefront with no public product API, so the crawler works the same way a visitor's browser does: it reads the product sitemap, the author directory, the category pages and the individual product pages.

## Fields saved

Each book is saved with only these fields:

- ISBN (ISBN-10 or ISBN-13 when the product page exposes one)
- Title (English title; the Bengali half of the product name is dropped)
- Author name (from the site's author categories; multiple authors are comma-separated)
- Publisher name (`Patra Bharati`)
- Number of pages
- Genres (from the site's genre categories)

Each record also keeps an internal `id` (the product page slug) so repeat runs update records instead of duplicating them.

Descriptions, prices, and image URLs are never stored. ISBNs must pass an ISBN-10/ISBN-13 checksum or they are discarded; missing values stay `null` instead of being guessed.

## How it works

1. `store-products-sitemap.xml` lists every product page (currently 747).
2. `/authors` plus `store-categories-sitemap.xml` identify the author categories; the navigation categories (Romance, Classics, …) are used as genres.
3. Every category page is followed through its `?page=N` pagination to build product → author and product → genre maps.
4. Every product page is parsed for the JSON-LD `Product` block (title, ISBN) and the embedded spec fields (`ISBN`, `No.of Pages`).
5. Records are merged, previous values are kept when a page temporarily omits a field, and the JSON is written atomically.

Requests are spread across a small thread pool with retries and backoff. A full run currently takes roughly 6–9 minutes.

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
3. Open Actions → Daily Patra Bharati catalogue crawl → Run workflow to test it immediately.
4. The scheduled workflow runs daily at 08:40 India Standard Time (03:10 UTC).
5. Each successful run commits the updated `patrabharati.json` to the repository.

> If this folder stays inside another repository as a subfolder, GitHub will not see its workflow. Either push `patrabharati-crawler` as its own repository, or move `.github/workflows/daily-crawl.yml` to the repository root and add `working-directory: patrabharati-crawler` to the run and `git add` steps.

## Safety and reliability

- Reads only publicly accessible pages and respects `robots.txt`.
- Uses a bounded thread pool, retries temporary failures with exponential backoff.
- Refuses to overwrite the JSON when the sitemap or the parsed catalogue is unexpectedly empty.
- Upserts by the stable product slug, keeping earlier values when a page omits a field.
- Products removed from the sitemap are dropped on the next successful run.
- Writes through a temporary file so a crash cannot leave a half-written catalogue.

Please respect the website's terms and rate limits.
