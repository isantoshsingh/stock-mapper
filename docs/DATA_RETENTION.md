# Data retention and deletion (Stock Mapper)

**Authority:** `PRODUCT_SPEC.md` §F10 (amended 2026-12-04, product-owner Option B).  
**Note:** This document reflects the product decision. Privacy-policy / App Store disclosures and legal review may still require separate verification.

## While the app is installed

| Data | Retention |
|---|---|
| Uploaded CSV + staged import rows | 30 days after `last_user_activity_at` on that import (`Imports::PurgeExpiredCsvJob`) |
| Sync logs + sync log rows | Up to 12 months from creation (`SyncLogs::PurgeExpiredJob`) |
| Supplier mappings, location settings, SKU index | Retained while useful for the merchant; subject to redact |

Meaningful user activity (opens import, mapping, apply, report download) updates `last_user_activity_at`. Background polling and automatic retries must not extend retention indefinitely.

## On `app/uninstalled`

1. Stop new inventory writes.
2. Clear Shopify credentials (access / refresh tokens).
3. Abandon in-flight uncertain batches as `needs_reconciliation_abandoned` and require a fresh preview before any later apply.
4. Mark the shop uninstalled (`uninstalled_at`).
5. **Keep** the shop row and operational / sync / mapping / upload / SKU-index data until `shop/redact`.
6. Do **not** delete operational data only because uninstall arrived.
7. Existing 30-day and 12-month clocks keep running; uninstall does not reset them.

## On `shop/redact`

Delete all remaining shop-scoped data and stored files (Active Storage blobs), including sync logs. Handlers must be idempotent under duplicate delivery.

## Interaction summary

```text
install → normal retention clocks
uninstall → credentials cleared, data retained, clocks still apply
shop/redact → full erase (end of retention for that shop)
```
