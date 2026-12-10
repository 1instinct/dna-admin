# spree_outbound

Spree 4.x extension for curating products sold by other stores. Give a product an affiliate link and it stays in your catalog, search and taxons, can't be added to a cart, and sends buyers to the merchant through a counted redirect.

This is the opposite direction from an affiliate program that pays people for sending buyers to you.

## Use

In the admin, open a product and choose **Outbound link**. Enter the link and store name. The tab also shows clicks by source for the last 30 days. Removing the link makes the product purchasable again.

## API

- `GET /api/v2/storefront/products` and `/:slug` gain `outbound`: `null`, or `{ merchant, show_price, path }`.
- `GET /api/v1/outbound/:slug?src=label` answers `302` to the merchant, or `404`. `src` is an optional campaign label (1 to 32 of `a-z`, `0-9`, `-`, `_`).

Clicks store a daily salted visitor hash, the source and the referring host, never a raw IP. Bots and repeats within 30 minutes aren't counted.

## Before you publish links

Show an affiliate disclosure near them, and check each program's rules on displaying its prices and images. `show_price` is off by default for that reason.

## Where it lives

Vendored in this repo and loaded from the Gemfile by `path`. Its migration is copied to `db/migrate`, and its tests are in `test/integration/outbound_products_test.rb`.
