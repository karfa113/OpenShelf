# Boichitro Daily Crawler

A Python crawler that reads the public WooCommerce Store API at Boichitro.in and saves a deduplicated catalogue to `boichitro.json`.

## Fields saved

Each book is saved with only these fields:

- ISBN (ISBN-10 or ISBN-13 when publicly exposed)
- Title
- Author name
- Publisher name
- Number of pages
- Genres

Each record also keeps the internal WooCommerce product `id` so repeat runs update records instead of duplicating them.

ISBN, pages, author and publisher come from public product attributes; title and author also fall back to the store's `Title || Author || ...` naming. Genres come from product categories. Fields may be `null` when Boichitro does not expose them publicly; the crawler does not invent missing metadata. ISBN is never guessed from the SKU.

## Patra Bharati corrections

`patrabharati_sync.py` enriches the Boichitro records published by Patra Bharati with the ISBN and page count shown on [patrabharati.com](https://www.patrabharati.com/):

- Reads every product from the site's `store-products-sitemap.xml` (currently 747 products).
- Takes ISBN and page count from the product page's embedded JSON-LD and spec fields.
- Matches by ISBN first, then by normalised title; fuzzy title matches require high confidence and are rejected when volume/number tokens differ.
- Existing ISBNs are only replaced on an ISBN or exact-title match; page counts from the site always win.
- Invalid (checksum-failing) ISBNs and ISBNs claimed by different titles are discarded.
- When several books share one title but have different authors, only the record whose author appears in the product URL is updated.

```bash
python patrabharati_sync.py            # dry run: report the changes
python patrabharati_sync.py --apply    # write boichitro.json
python patrabharati_sync.py --refresh  # re-download product pages (default uses the local cache)
```

The daily workflow runs the sync with `--refresh` after the Boichitro crawl, so the corrections survive each catalogue refresh.

## Run locally

```bash
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
python crawler.py
```

The default endpoint is:

`https://boichitro.in/wp-json/wc/store/v1/products`

You can override it with `BOICHITRO_PRODUCTS_API` if the site uses a different endpoint.

## Run every morning automatically (GitHub Actions)

1. Push this folder's contents to a GitHub repository.
2. Ensure Actions are enabled and the workflow has permission to write repository contents (Settings → Actions → General → Workflow permissions → Read and write permissions).
3. Open Actions → Daily Boichitro catalogue crawl → Run workflow to test it immediately.
4. The scheduled workflow runs daily at 08:00 India Standard Time (02:30 UTC).
5. Each successful run commits the updated `boichitro.json` to the repository.

GitHub Actions scheduled workflows may start a little later than the exact scheduled minute, depending on GitHub availability.

> If this folder stays inside a larger repository, GitHub will not see its workflow. Either push `boichitro-crawler` as its own repository, or move `.github/workflows/daily-crawl.yml` to the repository root and add `working-directory: boichitro-crawler` to the run and `git add` steps.

## Vercel note

Vercel's serverless filesystem is not a persistent place to store an evolving JSON file. Keep this crawler as a GitHub Actions workflow and let Vercel serve the repository/deployed JSON, or use persistent storage if you later need runtime writes.

## Safety and reliability

- Uses the public, unauthenticated WooCommerce Store API.
- Requests at most 100 products per page and follows pagination.
- Retries temporary request failures.
- Upserts by product ID.
- Does not erase the existing JSON if the API returns an empty catalogue or invalid response.
- Products absent from the latest catalogue are dropped on the next successful run.

Please respect the website's terms and rate limits. The script uses a short delay between pages.

## Related project

`../patrabharati-crawler/` is a self-contained crawler for [patrabharati.com](https://www.patrabharati.com/) that writes its own `patrabharati.json` with the same fields.

