# Gate A implementation notes

## Scope completed

- F1: Shopify `shopify_app` install/auth scaffolding, embedded layout with App Bridge + Polaris 2 CDN script order, dashboard empty state
- F2: Active location fetch/select/persist on `shop_settings`
- F3: CSV/TXT upload via Active Storage; production S3; dialect detection (§6)
- F4: Column mapping suggestions + persistence on `supplier_mappings`
- F5: Fingerprint-based mapping reuse with Change path

## Explicitly not implemented (later gates)

- SKU index / variant matching
- Inventory preview quantities
- `inventorySetQuantities` or any inventory writes
- Billing / plan enforcement
- Automatic CSV retention purge jobs

## Configuration

See `docs/AWS_S3_CONFIGURATION.md` and `.env.example`.

Pinned Admin API version: `2026-10` in `config/initializers/shopify_app.rb`.

## Architecture boundaries

- Layer 1: `Imports::DialectDetector`, `Imports::Creator`
- Layer 2: `Mappings::*`, `Imports::MappingApplier`, `Imports::HeaderConfirmer`
- Layer 3/4: not present in Gate A
