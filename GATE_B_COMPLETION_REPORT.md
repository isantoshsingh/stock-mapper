# Gate B Completion Report - Technical Handover for Review

**Product:** SKU-Based Inventory CSV Updater (Stock Mapper)  
**Repository:** `/Users/santosh/ror/daa/apps/stock-mapper`  
**Report date:** 2026-12-04 (updated after code-review fix rounds)  
**Audience:** Technical reviewer  
**Spec authority:** `PRODUCT_SPEC.md`  
**Gate A baseline commit:** `dfcd7aba1f33f31dba81c3d75e29a5cfe858e7bf`  
(`Complete Gate A: Shopify setup, CSV ingestion and mapping`)  
**Gate B git status:** Implemented on working tree; **not yet committed** (pending review preference)  
**Scope:** Gate B only (F6-F9), plus post-review hardening. Gate C (retention purge, billing, full compliance redact) was **not** started.

---

## 1. Executive verdict

**READY FOR TECHNICAL REVIEW**

Gate B delivers Layer 3 (SKU index, normalization, matching, eligibility, persisted preview) and Layer 4 (confirmed apply, batch-size-1 CAS mutation, idempotency, sync log, exceptions report) without inventory writes during preview.

Two reviewer passes (`CODE_REVIEW_REPORT.md` Round 1 + Round 2) were applied on the working tree. Valid Critical/High/Medium items from those reviews are fixed; deferred items are listed in §9.

| Evidence | Result |
|---|---|
| Automated suite | **86 runs, 280 assertions, 0 failures, 0 errors, 0 skips** (`bin/rails test`, 2026-12-04) |
| Live store | `forge-app.myshopify.com` via `shopify app dev --use-localhost` |
| Live apply | Preview compare `50` → proposed `42`; Shopify `available` verified `42` |
| Live conflict | `CHANGE_FROM_QUANTITY_STALE` → row/batch `conflict` (no new idempotency key) |
| Live embedded auth upload/apply | Bearer `Authorization` from Admin App Bridge session → import `#5` applied; Shopify `available` verified `55` |

**Not claimed:** full visual iframe click-through (file picker / checkbox clicks). Screen Recording permission for Computer Use was unavailable; Bearer-authenticated HTTP paths from a live Admin session were used instead. Incognito cookieless smoke was skipped by product-owner direction (Shopify login limitation).

---

## 2. Features implemented (F6-F9)

| Feature | Spec | Status | Notes |
|---|---|---|---|
| F6 SKU index refresh | §5.4 | Done | Paginated `productVariants`; throttle retries; fail closed if incomplete/failed |
| F6 Normalization | §5.1-5.2 | Done | Default trim/collapse/casefold; optional strip zeros/dashes (checkbox null-safe) |
| F6 Collisions / duplicates | §5.3 | Done | CSV dupes + multi-variant matches → `ambiguous` for all affected |
| F6 Eligibility | §4.2-4.3 | Done | Tracked + active level at selected location; apply-time re-check does not replace CAS value; throttle retries |
| F7 Persisted preview | F7 | Done | `preview_available_quantity`, proposed qty, counts, location snapshot |
| F7 Explicit confirm | F7 | Done | `confirm_apply` required; atomic `claim_applying!` before job |
| F8 Async apply | F8 | Done | `Inventory::ApplyJob` (Solid Queue in production); enqueue-after-commit on `ApplicationJob` |
| F8 CAS + `@idempotent` | §4 | Done | Batch size **1**; payload+key persisted before send; same-key reuse on unknown/HTTP errors |
| F8 Outcome classification | §4.4.4 | Done | success / conflict / unknown / transient / needs_reconciliation / failed; HTTP 5xx/401/429; `ACCESS_DENIED` → failed |
| F9 Exceptions report | F9 | Done | CSV with formula-injection escaping (`=+-@\t\r`); Bearer download helper |
| Bulk ops (>~25k variants) | §5.4.1 | **Not done** | Pagination only; see limitations |
| Inventory writes in preview | Forbidden | **Absent** | Confirmed by architecture + apply gate |

---

## 3. Architecture

### 3.1 Four-layer boundary (preserved)

| Layer | Role | Gate B components |
|---|---|---|
| 1 Dialect / ingestion | Parse CSV safely | Gate A + delimiter/blank-line hardening |
| 2 Mapping | Suggest/confirm columns | Gate A + `PreviewEnqueuer` after map/reuse; remap from `preview_ready` / `matching_failed` |
| 3 Staging / preview | Index, match, eligibility, persist preview | `Skus::*`, `Imports::{RowStager,Matcher,EligibilityChecker,PreviewBuilder}` |
| 4 Apply / report | Confirmed writes + audit | `Inventory::*`, sync log/rows, exceptions report |

No Gate C billing/retention purge. No React/SPA. GraphQL Admin API only.

### 3.2 Request / data flow

```mermaid
flowchart TD
  Map[Mapping saved or reused] --> Enq[BuildPreviewJob after commit]
  Enq --> Prep[IndexRefresher.prepare network]
  Prep --> Lock[shop.with_lock]
  Lock --> Commit[IndexRefresher.commit swap]
  Commit --> Stage[RowStager]
  Stage --> Match[Matcher against complete refresh]
  Match --> Elig[EligibilityChecker persist preview qty]
  Elig --> Ready[state preview_ready]
  Ready --> Confirm[Merchant confirm_apply + claim_applying]
  Confirm --> Job[Inventory::ApplyJob]
  Job --> Recheck[Eligibility re-check no CAS replace]
  Recheck --> Batch[Persist or reuse SyncBatch payload + key]
  Batch --> Mut[inventorySetQuantities @idempotent]
  Mut --> Log[SyncLog + SyncLogRow + exceptions CSV]
```

---

## 4. Database schema and migrations

### Migrations

| Migration | Purpose |
|---|---|
| `20261127072350_create_gate_b_domain_tables.rb` | Gate B domain tables + import columns |
| `20261127120000_nullify_import_row_fks_on_delete.rb` | `sync_batches` / `sync_log_rows` `import_row_id` → `ON DELETE NULLIFY` |
| `20261127130000_add_uninstalled_at_to_shops.rb` | Keep shop row for analytics on uninstall |

Schema version: `2026_11_27_130000`

### ERD (implemented)

```mermaid
erDiagram
  shops ||--o{ sku_index_refreshes : has
  shops ||--o{ shop_variant_skus : has
  sku_index_refreshes ||--o{ shop_variant_skus : builds
  shops ||--o{ imports : has
  imports ||--o{ import_rows : stages
  imports ||--o{ sync_logs : applies
  sync_logs ||--o{ sync_batches : batches
  sync_logs ||--o{ sync_log_rows : outcomes
  import_rows ||--o| sync_batches : optional
```

### Tables

| Table | Purpose | Key constraints |
|---|---|---|
| `sku_index_refreshes` | Completeness record per rebuild | status `pending`/`complete`/`failed` |
| `shop_variant_skus` | Whole-shop variant SKU snapshot | unique `(shop_id, variant_gid)`; index `(shop_id, normalized_key)` |
| `import_rows` | Staged rows + match/apply outcomes | unique `(import_id, row_number)` |
| `sync_logs` | Apply audit summary | shop + import FKs |
| `sync_batches` | One logical mutation | **unique `idempotency_key`**; unique `(import_id, batch_sequence)`; nullable `import_row_id` |
| `sync_log_rows` | Per-row report outcomes | sync_log FK; nullable `import_row_id` |
| `shops.uninstalled_at` | Analytics retention after uninstall | indexed; token cleared when set |

### Import columns added

`sku_index_refresh_id`, `normalization_fingerprint`, `strip_leading_zeros`, `strip_dashes`, `preview_built_at`, `preview_location_gid`, `preview_location_name`, counts (`matched`/`unmatched`/`ambiguous`/`invalid`/`eligible`/`distinct_sku`), `apply_confirmed_at`, `active_sync_log_id`

### Import states added

`matching`, `preview_ready`, `applying`, `applied`, `cancelled`, `matching_failed`

---

## 5. Files changed (Gate B + review hardening)

### New

- Models: `sku_index_refresh`, `shop_variant_sku`, `import_row`, `sync_batch`, `sync_log`, `sync_log_row`
- Services: `app/services/skus/*`, `imports/{row_stager,matcher,eligibility_checker,preview_builder,preview_enqueuer,exceptions_report}`, `inventory/*`
- Jobs: `Imports::BuildPreviewJob`, `Inventory::ApplyJob`
- JS: `authenticated_download_controller.js`
- Migrations: Gate B tables, nullify FKs, `uninstalled_at`
- Docs: this report; `CODE_REVIEW_REPORT.md`; cookieless smoke note update

### Updated (notable)

- `Import` — destroy order; `claim_applying!` (atomic + stale reclaim); `preview_location_current?`
- `Shop` — `mark_uninstalled!` (keep row, clear token); session retrieve returns nil when unusable; `installed`/`uninstalled` scopes
- `ImportsController` — preview enqueues job; checkbox coerce; location gate; cancel CAS
- `Settings::LocationsController` — Bearer form; re-queues `mapped` imports after location save
- `Creator` / `HeaderConfirmer` / `MappingApplier` — enqueue preview after commit; remap from preview states
- `IndexRefresher` / `PreviewBuilder` — fetch outside lock; swap+stage+match under one shop lock; throttle retries
- `ApplyRunner` / `MutationClient` / `OutcomeClassifier` — HTTP errors, same-key reuse, sequence continuation, merchant-safe abort messages
- Stimulus authenticated form/upload — replace `body` only (keep Stimulus connected)
- `ApplicationJob` — `enqueue_after_transaction_commit = true`
- `AppUninstalledJob` — `mark_uninstalled!` (no shop destroy)

---

## 6. Shopify GraphQL operations

Pinned Admin API version: **2026-10** (from `ShopifyApp.configuration.api_version`).

| Operation | Purpose |
|---|---|
| `productVariants(first: 100, after:)` | Whole-shop SKU index build |
| `inventoryItem` + `inventoryLevel(locationId:)` + `quantities(names: ["available"])` | Preview eligibility + apply re-check |
| `locations(..., includeInactive: false, includeLegacy: false)` | Apply-time location still active |
| `inventorySetQuantities(input:) @idempotent(key:)` | Inventory write |

### Mutation binding (verified against docs + live store)

| Requirement | Implementation |
|---|---|
| Quantity name | `available` |
| Reason | `correction` |
| CAS | `changeFromQuantity` = persisted preview qty; never `null` |
| Idempotency | `@idempotent(key:)` UUID on `SyncBatch`; reused on unknown/HTTP retry |
| Reference URI | `gid://stock-mapper/SyncBatch/{id}` |
| Batch size | **1** quantity input |
| Persist before send | payload + key written first |

Docs:
- https://shopify.dev/docs/api/admin-graphql/2026-10/mutations/inventorySetQuantities
- https://shopify.dev/docs/api/usage/idempotent-requests
- https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency

---

## 7. Inventory safety and idempotency

1. No mutation without `preview_ready` + atomic `claim_applying!` + explicit `confirm_apply`.
2. Preview never calls `inventorySetQuantities`.
3. Apply-time eligibility re-check does **not** replace `preview_available_quantity`.
4. Terminal row outcomes are not written again.
5. `CHANGE_FROM_QUANTITY_STALE` → `conflict` (no automatic retry / no new key for that payload).
6. Network/HTTP 5xx/429/unknown/transient → same key + same payload retry; 2-hour window / attempt caps → `needs_reconciliation`.
7. Idempotency mismatch / previous-attempt-failed → `needs_reconciliation` (no blind new key).
8. Stuck `sending` batches are recovered and retried with the same key; new batches continue `batch_sequence` from import max.
9. Uninstall abandons in-flight batches, resets `applying`/`matching` imports, clears token, **keeps** shop + sync data for analytics (`uninstalled_at`).
10. Shop-level lock around index **swap** + stage + match prevents concurrent preview races; catalogue fetch stays outside the lock.
11. Apply blocked when preview location ≠ current shop setting.
12. Background jobs bail early when `shop.uninstalled?`.

### Fixes from live testing + code review (included)

| Issue | Fix |
|---|---|
| Reused stale complete index for same normalization fingerprint | Always rebuild at matching start (§5.4.1 freshness) |
| Concurrent preview jobs `delete_all` raced mid-match | `prepare!` outside lock; `commit!`+stage+match under one `shop.with_lock` |
| Import/shop destroy FK violations | Destroy order + `ON DELETE NULLIFY` on import_row FKs |
| HTTP 5xx aborted apply / new idempotency key | `MutationClient` catches `HttpResponseError`; same-key reuse |
| Double-submit apply | `claim_applying!` CAS on state |
| Preview enqueue before commit | Enqueue after transaction + `ApplicationJob.enqueue_after_transaction_commit` |
| Sync preview request timeouts | `POST preview` enqueues `BuildPreviewJob` |
| Unticked normalization checkboxes → 500 | Hidden `0` inputs + boolean coerce |
| Empty token after uninstall/reinstall | Session retrieve returns nil until new token stored |
| Remap / stuck `mapped` without location | Remap allowed; Build preview UI; location save re-queues |

---

## 8. Test coverage and results

### Automated

```text
Command: bin/rails test
Date: 2026-12-04
Result: 86 runs, 280 assertions, 0 failures, 0 errors, 0 skips
```

| Area | Tests |
|---|---|
| Normalization | defaults, optional rules, fingerprint stability |
| Index refresh | success insert, GraphQL fail-closed, rebuild freshness, throttle retry |
| Matcher | match / unmatched / multi-variant ambiguous / CSV duplicate ambiguous / incomplete fail-closed |
| Preview builder | persisted compare qty; location required → `matching_failed` |
| Dialect / header | blank-line semicolon detection; column AA+; nil header rejected |
| Outcome classifier | success / conflict / unknown / HTTP 401/429/503 / `ACCESS_DENIED` → failed |
| Apply runner | CAS payload, batch size 1, conflict terminal, same-key retry, sequence continuation, location abort reset, stuck-batch reuse |
| Import destroy / claim | destroy with sync batches; atomic `claim_applying!` |
| Uninstall | keep shop; clear token; abandon batches; session retrieve nil until reinstall |
| Controller | apply confirmation + enqueue; duplicate claim; preview enqueue; mapping without checkboxes |
| Exceptions report | formula injection escaping |

### Live development store (`forge-app.myshopify.com`)

| Scenario | Evidence |
|---|---|
| Index + match | SKU `SM-GATEB-001` on The Minimal Snowboard; unmatched `MISSING-SKU-XYZ` |
| Location | App setting aligned to **Shop location** (inventory levels exist there) |
| Apply #1 | preview `50` → proposed `42`; Shopify available **42** |
| Conflict | preview `42` → proposed `99`, external qty change; `CHANGE_FROM_QUANTITY_STALE` → `conflict` |
| Embedded auth upload/apply | Live Admin iframe `id_token` Bearer POST `/imports` → import `#5`; confirm apply → Shopify available **55** |
| Admin UI shell | Chrome opened `admin.shopify.com/store/forge-app/apps/stock-mapper` (logged-in, non-Incognito) |

### Explicit non-claims

- Full visual iframe click-through (file input / checkbox mouse automation) was not completed.
- Incognito / third-party-cookie-blocked smoke was not re-run (owner: Shopify login limitation).
- Bulk operations path for very large catalogues was not implemented or load-tested.
- Webhook HMAC 401 suite was not expanded in Gate B.
- Production S3 upload was not executed.
- Full 2-hour restore-rate reconciliation worker for `needs_reconciliation` / `likely_applied` is not implemented (Gate C / follow-up).

---

## 9. Known limitations and unresolved risks

| Severity | Item |
|---|---|
| Medium | No Admin API bulk-operation fallback for catalogues beyond comfortable pagination (**M10**) |
| Medium | Matcher still loads index into Ruby and updates rows one-by-one (**M9**) |
| Medium | Apply backoff improved with jitter but full restore-rate + reconciliation path incomplete (**M8**) |
| Medium | `shopify.app.toml` relative webhook URI resolves to localhost under `--use-localhost`; Shopify rejects localhost webhook URLs for preview config updates |
| Medium | Gate B changes are uncommitted until reviewer/owner requests commit |
| Medium | **Owner decision (R2-12):** keep shop for analytics vs `shop/redact` erasure — anonymized aggregates policy needed before Gate C |
| Low | Apply job processes eligible rows sequentially in one job (batch size remains 1) |
| Low | Duplicate header names always resolve to first column (**L6**); silent mapping name overwrite (**L2**) |
| Low | Incognito cookieless formal sign-off still open from Gate A |
| Deferred (Gate C) | 30-day CSV purge; compliance redact job bodies; billing |

Review history: `CODE_REVIEW_REPORT.md` (Round 1 findings + Round 2 fix review). Valid items through R2-11 addressed in working tree; R2-12 awaits product decision.

---

## 10. Manual verification checklist for reviewer

### Already executed (do not need re-proof unless desired)

- [x] Automated suite green (86/280)
- [x] Live apply changes Shopify `available` to proposed qty
- [x] Live CAS conflict path
- [x] Bearer-authenticated upload + confirm apply from Admin session token

### Recommended reviewer spot-checks

1. Open Admin app on `forge-app` with `shopify app dev` running.
2. Open import `#5` (or create a new upload) and confirm preview table shows current vs proposed.
3. Save mapping with **both** normalization checkboxes unticked (must not 500).
4. Download exceptions report for an applied import (unmatched/conflict rows).
5. Confirm no inventory mutation occurs while only viewing preview.
6. Optional: uninstall → confirm shop row retained with `uninstalled_at`; reinstall → token restored / `uninstalled_at` cleared.
7. Optional: enable Screen Recording for agent UI click-through, or manually click Apply once on a fresh preview.

---

## 11. Remaining blockers

| For technical review | None |
|---|---|
| For merge/commit | Owner decision to commit Gate B working tree |
| For production | AWS S3 bucket/IAM/SSE; non-localhost webhook URLs; Incognito smoke if still required for App Store |
| For Gate C | Decide analytics retention vs `shop/redact` anonymization |

---

## 12. Recommendation

**Gate B is ready for technical review** (including post-review hardening through Round 2).

Do not start Gate C until this report is reviewed and approved, and the analytics/`shop/redact` retention decision (R2-12) is recorded.

---

*End of Gate B completion report.*
