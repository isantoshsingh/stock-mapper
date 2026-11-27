# Stock Mapper

Shopify public app (Rails 8) for format-agnostic supplier CSV inventory updates.

**Authoritative product rules:** `PRODUCT_SPEC.md`

## Gate A status

Gate A (F1–F5) is implemented: install shell, location setup, CSV upload/dialect detection, column mapping, and fingerprint reuse.

Inventory matching, preview, and writes are **not** implemented.

## Stack

- Rails 8.1 + PostgreSQL
- `shopify_app` + GraphQL Admin API `2026-10`
- Hotwire + Polaris Web Components 2 (`polaris-2.js`)
- Solid Queue / Cache / Cable
- Active Storage → Amazon S3 in production (`us-east-1`)

## Setup

```bash
cp .env.example .env
bundle install
bin/rails db:prepare
bin/dev
```

Configure Shopify CLI / Partner app credentials (`SHOPIFY_API_KEY`, `SHOPIFY_API_SECRET`, `HOST`).

S3 production setup: `docs/AWS_S3_CONFIGURATION.md`

## Tests

```bash
bin/rails test
```

## Docs

- `docs/GATE_A.md`
- `docs/AWS_S3_CONFIGURATION.md`
- `PRODUCT_SPEC.md`
