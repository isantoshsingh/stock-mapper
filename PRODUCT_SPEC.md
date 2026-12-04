# Build Specification: SKU-Based Inventory CSV Updater

**Audience:** AI coding agent (Cursor)  
**Product owner:** User  
**Primary implementation tool:** Cursor  
**Research/review tools:** Grok and ChatGPT  
**Stack:** Rails 8 + PostgreSQL + Shopify app template (`shopify_app` gem, Shopify CLI) + Hotwire + Polaris Web Components  
**Status:** Authoritative product and engineering specification  
**Revision:** Incorporates independent review findings C1-C8 (`shopify-spec-review.md`), verified against Admin API **2026-10**  
**Scope:** MVP only. Do not expand scope.

---

## 0. Instructions to the coding agent

You are implementing a production-minded Shopify public app. Treat this document as the authoritative product specification.

1. Do not silently change product behaviour, scope, pricing, data-retention rules, or write semantics.
2. Do not assume Shopify API behaviour from memory. Before implementing Shopify integrations, verify the exact API version, GraphQL fields, scopes, webhook requirements, App Bridge setup, and Polaris Web Components APIs against current official Shopify documentation.
3. Record the official documentation URL and the API version used for every material Shopify integration decision.
4. If documentation conflicts with this specification, stop and report the conflict with the relevant official documentation. Do not silently choose.
5. If an implementation detail is unspecified, follow §19 (Ambiguity protocol).
6. Do not begin implementation until you have inspected the repository and reported its current state.
7. Work only on the current development gate. Do not start later gates without approval.
8. Never claim a feature or test passed unless you actually ran it and observed the result.
9. Do not use production credentials or production stores for development tests.
10. Do not make real inventory changes without an explicit, confirmed test on a development store.

At the start of each task:
- Read this specification.
- Inspect the relevant existing code and tests.
- Summarize the intended change and files likely to be affected.
- Identify any unresolved requirement or Shopify API uncertainty.
- Implement only after the task is sufficiently specified.

At the end of each task:
- Summarize files changed.
- Report commands and tests actually run, with results.
- Report any untested behaviour.
- Report decisions made and their rationale.
- List scope pressure or blockers.
- Do not mark a gate complete until its Definition of Done is met.

---

## 1. Mission and end goal

Build a **format-agnostic Shopify app** that lets a merchant upload a supplier CSV, map two columns (SKU and Quantity), preview the resulting Shopify inventory changes, and apply them safely. The app must provide a sync log and a downloadable exceptions report.

The product is a **mapping wizard + safe inventory writer**. It is not a CSV parser for specific suppliers and not an inventory management suite.

**Single measurable end goal:** A merchant can take a supplier CSV they have never uploaded before and go from upload to applied inventory update in under 5 minutes, with no silent data corruption. On later uploads using the same file structure, a saved mapping should take the merchant directly to preview.

If a feature does not make upload → map → preview → apply → reuse faster, safer, or more trustworthy, it is out of scope.

Sales between preview and apply that change `available` produce a compare-and-swap **conflict**. That is expected safety behaviour within the 5-minute goal; the merchant creates a fresh preview. Do not auto-retry conflicts.

---

## 2. Non-negotiable technical constraints

- Rails 8, PostgreSQL in development, test, and production. Do not use SQLite or MySQL.
- Use the official Shopify Rails app template and `shopify_app` gem conventions for OAuth, sessions, and webhooks. Use Shopify CLI for app generation, configuration, and development tunnelling. The official Ruby template's React frontend must **not** be retained; replace it with Hotwire + Polaris Web Components.
- Inspect the currently supported Shopify app template before generating or modifying the app. Verify Rails compatibility against official documentation.
- Use the embedded App Home iframe model for a public app with a Rails backend.
- **UI:** Polaris Web Components via CDN **`https://cdn.shopify.com/shopifycloud/polaris-2.js`** (Polaris 2 stable channel). Not Polaris React. Not `polaris.js` or `polaris-1.js`. Use server-rendered Rails views with Hotwire (Turbo + Stimulus). No React, Vue, Next.js, or SPA.
- Layout `<head>` order (binding):
  1. `<meta name="shopify-api-key" content="...">`
  2. `https://cdn.shopify.com/shopifycloud/app-bridge.js` as the first parser-blocking script (no `async`, `defer`, or `type="module"`)
  3. `https://cdn.shopify.com/shopifycloud/polaris-2.js`
  4. Then Rails/importmap assets  
  Verify Turbo Drive does not break this order.
- Do not assume Polaris React component names map directly to Web Components. Use only components documented for Polaris 2. Verify component names, attributes, events, and accessibility requirements before use.
- Use App Bridge Web Components/SDK where required for Shopify admin chrome, navigation, title bars, and feedback.
- **Embedded authentication (binding):**
  - The app must function without third-party cookies or localStorage (including Chrome Incognito). App Store requirement 1.1.1.
  - Authenticate embedded requests with the App Bridge ID token (`Authorization: Bearer …`), not Rails cookie session alone.
  - File uploads and CSV/log downloads must not use unauthenticated bare `<a href>` links. Use `fetch` plus blob download (MVP default) or a short-lived signed URL minted after a token-authenticated request.
  - Validate CSRF in a cookieless-safe way consistent with the chosen Hotwire/token pattern.
- Use Rails 8 defaults: Solid Queue, Solid Cache, and Solid Cable where needed. Do not add Sidekiq, Resque, Delayed Job, GoodJob, or Redis unless the official Shopify template or existing repository demonstrably requires it. If an exception is required, stop and explain why before adding it.
- Use Shopify GraphQL Admin API only. No REST Admin API calls.
- Pin one supported stable GraphQL Admin API version in configuration. For this specification, target **2026-10**, unless it is no longer supported when implementation begins. If it is unavailable, stop and recommend the newest stable supported version with the relevant official documentation.
- Record the API version on every sync log.
- Public apps must use **expiring offline access tokens**. Token refresh must be serialized per shop across Solid Queue workers. Do not treat refreshable auth failures as permanent permission errors.
- Use Shopify App Pricing for a new public app, configured through the Partner Dashboard. Do not build custom payment processing. Determine entitlement with Partner API `activeSubscription` (see §F12). Do not assume legacy Billing API flows apply.
- Do not introduce new infrastructure services beyond what this specification already approves. **Durable file storage (binding):** Amazon S3 via Rails Active Storage. Use the Active Storage `amazon` service in production (and any non-local shared environments). Do not store production uploads on ephemeral local disk. Do not switch to another object-storage provider without product-owner approval. Development and test may use Disk/`test` services; production must use S3.
- Do not add gems or frameworks without explaining why they are necessary and obtaining approval.
- Prefer simple Rails conventions over custom abstractions.

**Docs verified for this section (2026-10 era):**  
https://shopify.dev/docs/api/app-home/latest/web-components/versioning · https://shopify.dev/docs/apps/build/app-home/polaris2 · https://shopify.dev/docs/apps/launch/shopify-app-store/app-store-requirements

---

## 3. Product architecture: four layers

Keep these responsibilities separate.

### Layer 1 - Dialect detection and ingestion
Determine encoding, delimiter, and header presence. Parse the CSV safely. Do not assume a fixed supplier format.

### Layer 2 - Mapping suggestion and confirmation
Use deterministic alias matching to suggest SKU and Quantity columns with a confidence level. The merchant confirms or corrects the mapping. Save mappings per shop and supplier/template.

### Layer 3 - Staging and preview
Parse and validate rows, normalize SKUs for matching only, build/refresh the per-shop SKU index, match against that index, detect duplicates/collisions, check eligibility, and persist a preview snapshot. **Never write to Shopify during upload, mapping, matching, or preview.**

### Layer 4 - Apply and report
Re-check eligibility only (never replace compare values), apply only explicitly confirmed eligible rows using Shopify compare-and-swap and idempotency, persist outcomes, and provide a downloadable exceptions report.

Do not collapse these layers into one service or job. Clear service boundaries are required.

---

## 4. Inventory write semantics - binding

The supplier quantity is treated as the merchant's intended absolute `available` quantity at one explicitly selected Shopify location.

Setting `available` leaves `committed` (and other non-available states) unchanged; `on_hand` is the sum of states including `available` and `committed`. This product intentionally sets **`available`**, not `on_hand` (§18).

### 4.1 Mutation and API version

Pinned Admin API version: **2026-10**.

- Use GraphQL Admin API `inventorySetQuantities` with quantity name `available`.
- For API version 2026-04 and later, every quantity input must include `changeFromQuantity`.
- Use `changeFromQuantity` equal to the exact quantity captured and persisted during preview.
- Never pass `null` to opt out of the compare-and-swap check.
- Do not use the older `compareQuantity` or `ignoreCompareQuantity` fields when targeting 2026-04 or later.
- Use the required GraphQL `@idempotent(key: ...)` directive for each mutation request.
- **`reason` (binding):** use the documented value **`correction`**.  
  Verified against Shopify's inventory quantity reason list for set-quantity flows (includes `correction`, `cycle_count_available`, `damaged`, `movement_*`, `other`, `promotion`, `quality_control`, `received`, `reservation_*`, `restock`, `safety_stock`, `shrinkage`). Source: https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states  
  Input field docs: https://shopify.dev/docs/api/admin-graphql/2026-10/input-objects/InventorySetQuantitiesInput
- **`referenceDocumentUri` (binding):** one GID **per SyncBatch**:  
  `gid://stock-mapper/SyncBatch/{id}`  
  Format verified: `gid://[your-app-name]/[entity-type]/[id]` per InventorySetQuantitiesInput. If the final Partner app handle differs from `stock-mapper`, update the namespace component only after product-owner confirmation; do not invent alternate schemes.
- Valid merchant quantity range for this app: integers **0 through 1_000_000_000** inclusive. Outside that range → `invalid`. Never send negatives. (Shopify rejects totals above 1_000_000_000 / below -1_000_000_000; this app additionally forbids negatives.)
- Mutation `quantities` array length must be ≤ **250** and respect GraphQL cost limits. MVP default length is **1** (see §4.4).
- Verify the exact schema and mutation response for the pinned API version before implementation. Mutation: https://shopify.dev/docs/api/admin-graphql/2026-10/mutations/inventorySetQuantities

### 4.2 Preview snapshot is authoritative

- During preview, fetch and persist the current `available` quantity for each eligible inventory item at the selected location.
- The persisted preview quantity is the compare value used during apply.
- Do not re-fetch the *available quantity* immediately before writing and replace the saved compare value. Doing so would defeat the merchant-reviewed preview's stale-data protection.
- Immediately before apply (and again before each batch if apply is long-running), perform an **eligibility-only** re-check that must not alter compare values:
  - selected location still belongs to the shop and `isActive` is true;
  - inventory item `tracked` is true;
  - an **active** inventory level exists at that location (query with inactive levels excluded / `includeInactive: false` equivalent).
  Rows that fail eligibility become `invalid` or `skipped` with a clear reason and are not sent in any mutation.
- At apply, Shopify itself performs the compare-and-swap check against the persisted preview value.
- If the current Shopify quantity differs from the saved preview quantity, mark the row `conflict`. Record the error and, where safely available, the latest Shopify quantity.
- Do not automatically retry a conflict.
- The merchant must create a fresh preview to apply a changed quantity.
- Never call `inventoryActivate` or bulk activation. Automatic activation remains out of scope.

**API note (2026-04+):** quantity mutations can create an inactive `InventoryLevel` and store a quantity without making the item sellable. Eligibility rules exist specifically to prevent that silent corruption. Source: https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states

### 4.3 Eligible rows only

- Only rows with status `matched`, a valid integer quantity in **0..1_000_000_000**, a unique exact Shopify variant match (via the SKU index), inventory tracking enabled, and an **active** inventory level at the selected location may be applied.
- A quantity of zero is valid and must be written as zero.
- Empty, decimal, negative, malformed, or out-of-range quantities are `invalid`; never interpret them as zero.
- If the variant is not stocked at the selected location, has only an inactive level, or has no usable active inventory level there, do not silently activate or stock it. Mark the row `invalid` with a clear reason.
- Variants absent from the CSV are untouched. Never zero, delete, or otherwise change absent variants.
- Only the quantity is written. Never write a normalized SKU or change a product/variant SKU.

### 4.4 Batches, idempotency, retries, and reconciliation - binding

Idempotency docs: https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency · https://shopify.dev/docs/api/usage/idempotent-requests

#### 4.4.1 Batch size

- **MVP default batch size is one inventory item per mutation.**
- Multi-row batches (max 250 inputs; GraphQL cost ≤ 1000) are forbidden until a development-store integration test documents atomicity and per-row outcome semantics for mixed success and `CHANGE_FROM_QUANTITY_STALE`.
- If that test cannot establish safe per-row outcomes, keep batch size at 1.
- Official example responses may return `quantityAfterChange: null`; do not rely on that field alone for reconciliation.

#### 4.4.2 Logical batch identity

- One `SyncBatch` row = one logical mutation = one persisted payload + one idempotency key (UUID) + one API version + one `referenceDocumentUri`.
- Persist `SyncBatch` (payload, key, state, `first_sent_at` when first attempted) **before** sending.
- A retry of the **same** logical batch must reuse the same idempotency key and the **exact same** payload. Never mutate a persisted payload under an existing key.

#### 4.4.3 Same-key retry vs new logical batch

**Same-key retry** (identical payload only) for transient/unknown signals listed in §4.4.4.

**New logical batch (new key)** is allowed only when **all** of the following hold:
1. The prior batch has a *definite* terminal rejection for which that payload will not be applied (e.g. single-item `CHANGE_FROM_QUANTITY_STALE`, or permanent validation errors).
2. Remaining eligible rows still have non-terminal apply outcomes.
3. Each new batch keeps the original preview `changeFromQuantity` values unchanged.
4. The prior batch outcome was never `unknown` or `needs_reconciliation`.

**Unknown / `needs_reconciliation` batches:** never re-batch, never mint a new key, never change payload. Reconcile first. Further merchant writes require a fresh preview after reconciliation is complete or abandoned.

#### 4.4.4 Outcome classification (binding)

| Signal | Classification | Action |
|--------|----------------|--------|
| Network / timeout / connection loss after submit | unknown | Same key + same payload retry |
| HTTP 5xx | unknown | Same key + same payload retry |
| Top-level GraphQL `errors[]` `INTERNAL_SERVER_ERROR` (often HTTP 200) | unknown | Same key + same payload retry |
| Top-level `THROTTLED` / cost throttle (often HTTP 200) | transient | Back off using restore rate; same key + same payload |
| `userErrors` `IDEMPOTENCY_CONCURRENT_REQUEST` | transient | Same key + same payload retry after short backoff |
| HTTP 401 / `ACCESS_DENIED` from expired offline token | auth refresh | Serialize per-shop token refresh; then same-key retry |
| `CHANGE_FROM_QUANTITY_STALE` | conflict | Mark row `conflict`; do not retry that batch payload |
| Permanent validation (`INVALID_*`, `NON_MUTABLE_*`, etc.) | failed / invalid | Terminal for that batch; no same-key payload change |
| `IDEMPOTENCY_KEY_PARAMETER_MISMATCH` | needs_reconciliation | Alert; treat as client bug; no automatic new key |
| `IDEMPOTENCY_PREVIOUS_ATTEMPT_FAILED` | needs_reconciliation | Do not blindly mint a new key. Reconcile. Only after reconciliation proves no write applied may remaining eligible work proceed as a **new** logical batch (new key, unchanged preview CAS values) |

#### 4.4.5 Retry timing and 24-hour window

- Shopify retains idempotency keys for approximately **24 hours**.
- Automatic retries use bounded exponential backoff with jitter.
- **Automatic retry wall-clock cap: 2 hours** from `first_sent_at` (well under 24 hours).
- If still uncertain after the cap → mark batch `needs_reconciliation` and stop automatic writes for that batch.
- After key expiry, do not resend the old payload as if still protected by the key.
- During reconciliation after expiry or uncertainty:
  - If current Shopify `available` **equals proposed** → record `likely_applied` (reconciled), not `conflict`.
  - If current equals preview and differs from proposed → treat as not applied only after explicit reconciliation rules; prefer requiring a merchant fresh preview before any new write.
  - Never overwrite an already-terminal row outcome from a cached idempotent replay (replays may differ from the original response).

#### 4.4.6 Duplicate jobs and uninstall

- Prevent duplicate job execution using database-level state transitions/locking and persisted idempotency keys. Do not rely only on in-memory locks.
- Re-running apply for the same staged import must not double-write. Rows with terminal outcomes are not written again.
- On `app/uninstalled` while apply is in flight: stop new writes; mark in-flight `unknown` batches as `needs_reconciliation_abandoned`. Do not attempt Shopify reconciliation after token revoke.

### 4.5 Location

- Each shop must select one target inventory location during setup.
- Store the selected Shopify Location GID per shop.
- Apply is blocked until a location is selected and verified to belong to that shop and to be **active**.
- Location picker lists **active** merchant locations only (default `locations` behaviour). Do not offer inactive locations.
- **Fulfillment-service / legacy locations are excluded from MVP** (do not pass `includeLegacy` unless the product owner explicitly enables it later).
- Re-verify the location is still active at apply time (eligibility re-check in §4.2).
- Every inventory lookup and write must use this location.
- Multi-location targeting is deferred.

---

## 5. SKU matching and normalization - binding

### 5.1 Default normalization

Default rules:
- Trim leading and trailing whitespace.
- Collapse repeated internal whitespace to one space.
- Compare case-insensitively.

Do not remove punctuation, dashes, periods, slashes, or leading zeros by default.

### 5.2 Optional supplier-specific rules

The merchant may enable:
- Remove leading zeros.
- Remove dashes.

Rules are saved per supplier mapping. Enabled rules must be visible in the mapping and preview. Do not introduce other normalization rules without approval.

### 5.3 Collision and duplicate rules

- Normalize for matching only. Preserve the original CSV SKU for display and reporting.
- If the CSV contains two or more non-empty rows with the same normalized SKU, mark **all affected rows** `ambiguous`, even if the original strings are identical.
- If two distinct original SKUs collapse to the same normalized key, mark all affected rows `ambiguous`.
- If one normalized SKU resolves to more than one Shopify variant, mark all affected rows `ambiguous`.
- Never select the first or last match.
- Never auto-resolve a collision.
- A row can have exactly one primary status: `matched`, `unmatched`, `ambiguous`, or `invalid`.
- Conflict is a terminal apply outcome for a previously matched row and is represented in the sync outcome/report. It is not a pre-apply matching status.
- Ambiguous and invalid rows must be included in the exceptions report with a precise reason.

### 5.4 Shopify matching scope and SKU index (whole-shop uniqueness)

Shopify SKUs are case-sensitive and may duplicate across variants. Optional normalization means Shopify search for a normalized key can miss other raw SKUs that collapse to the same key. Therefore:

- Match against variants across the entire shop, not only one product or collection.
- **Do not use Shopify search hits as proof of uniqueness or as the sole candidate set.**
- Maintain a per-shop durable SKU index in PostgreSQL (`ShopVariantSku` or equivalent) with one row per ProductVariant: variant GID, inventory item GID, raw Shopify SKU, normalized key (under the rules used for that index build), and refresh metadata.

#### 5.4.1 Index freshness and completeness (binding)

**When to build/refresh:**
- At the **start of Layer 3 matching** for each import, build or refresh the shop SKU index using that import's active normalization rules before matching any CSV rows.
- If an existing index's `normalization_fingerprint` (hash of the normalization rule set) does not match the import's rules, rebuild the entire index for those rules before matching.
- Do not reuse an index from a previous import without confirming the fingerprint and a successful completeness marker.

**Completeness guarantee:**
- Prefer paginated GraphQL when the catalogue is under the GraphQL connection pagination limit (25,000 objects). Page until `hasNextPage` is false.
- For larger catalogues, use Admin API **bulk operations** (enable in the Dev Dashboard; not a new infrastructure service). Wait until the bulk operation completes successfully and ingest every returned variant row.
- Persist a completeness record on the index refresh: `status=complete`, `variant_count`, `refreshed_at`, and (when available) cursor/bulk operation ID.
- Matching **must not start** unless the latest refresh for the required fingerprint has `status=complete`. If refresh fails or is incomplete, fail the import matching step with a clear error; never match against a partial index.

**Freshness guarantee:**
- The index is a **point-in-time snapshot** taken at matching start for that import.
- Uniqueness for that import is defined solely against that snapshot.
- SKU edits in Shopify after the snapshot may leave the index stale until the next import's refresh; that is accepted for MVP. Do not stream live SKU webhooks in MVP.
- Apply-time eligibility re-check (§4.2) must not re-run SKU uniqueness matching or replace the bound variant GID for a row.

**Uniqueness rule:**
- A CSV normalized key is a unique match only when exactly one index row's normalized key equals it.
- Zero rows → `unmatched`. Two or more → `ambiguous` for all affected CSV rows.
- Persist ProductVariant GID and InventoryItem GID only for unique matches.
- Confirm inventory tracking and **active** location inventory-level eligibility before marking a row eligible for apply.
- Handle GraphQL cost-based throttling during index build.
- Escape any residual search values safely if used for optimization; search is never authoritative for uniqueness.
- Do not load every variant only into memory; persist incrementally.

---

## 6. CSV encoding, delimiter, and header detection - binding

### 6.1 Encoding

1. Detect and remove a UTF-8 BOM when present.
2. Otherwise attempt strict UTF-8 decoding.
3. If strict UTF-8 fails, treat the file as Windows-1252 and show a visible warning that this encoding was assumed.
4. Provide a merchant control to change the encoding and re-parse.
5. Do not use Latin-1 as a fallback.
6. If decoding still fails or the file contains invalid byte sequences after the selected conversion, reject it with a useful error. Never silently replace bytes.

### 6.2 Delimiter

Candidates: comma, semicolon, tab, and pipe.

- Use Ruby's quote-aware CSV parser. Never split rows or columns using a naive string split.
- Evaluate a bounded sample of logical CSV records, not physical lines, because quoted fields can contain newlines.
- Select a delimiter only when it produces a consistent column count greater than one across the sample.
- If no delimiter is clearly consistent, or the file has one column, default to comma and show a warning.
- Show the detected delimiter and allow the merchant to override it.
- Malformed quoting must produce a clear parse error with the relevant record/row context. Do not silently repair malformed CSV.

### 6.3 Header detection

Do not use a simple numeric/non-numeric test.

Use a deterministic confidence-based approach:
1. Check the first row against the known SKU and Quantity alias dictionaries.
2. Evaluate whether the first row's values resemble headers relative to subsequent logical records.
3. Evaluate whether subsequent records resemble SKU and quantity data.
4. If there is strong alias evidence, suggest a header row.
5. If there is strong evidence that the first row is data, treat the file as headerless.
6. If confidence is low or conflicting, ask the merchant to confirm whether the file has a header row.

For headerless files, generate positional labels (`Column A`, `Column B`, etc.). The merchant chooses columns by position.

The detected dialect and any warnings must be visible and overridable before mapping.

---

## 7. Mapping and saved templates

### 7.1 Alias suggestions

- Use a deterministic, documented alias dictionary for SKU and Quantity.
- Normalize header text for comparison (case, surrounding whitespace, repeated whitespace, and harmless punctuation).
- No AI/LLM inference, external AI API, or probabilistic model.
- Show a confidence level and the suggested columns.
- If suggestions are uncertain or both fields map to the same column, require manual confirmation.
- Merchant confirms both mappings in one step.
- Merchant provides a supplier/template name.

### 7.2 Mapping fingerprint and reuse

A saved mapping belongs to `(shop, supplier/template name)` and includes:
- SKU column identity.
- Quantity column identity.
- Header-presence setting.
- Normalization settings.
- Relevant dialect/encoding overrides.

Create a deterministic fingerprint from normalized header structure, column positions, and header-presence status.

- Reuse a saved mapping automatically only when the incoming file's fingerprint matches the saved fingerprint and the mapping remains valid.
- Supplier name alone is never sufficient to auto-apply a mapping.
- If the fingerprint does not match, ask the merchant to confirm or update the mapping.
- Show a banner when a saved mapping is reused, with a Change action.
- Do not silently reinterpret a changed file structure.

---

## 8. MVP features and Definition of Done

Build in the following order. Each feature requires automated tests.

### F1. App installation and embedded shell
- OAuth installation works on a Shopify development store.
- App renders in Shopify Admin using the supported App Home iframe model and App Bridge conventions.
- Session/token handling follows current official Shopify Rails/`shopify_app` conventions with **token-based** embedded auth (§2).
- Expiring offline access tokens enabled; per-shop serialized refresh.
- Dashboard uses Polaris Web Components via **`polaris-2.js`** with required script order (§2).
- Cookieless/incognito smoke test required for Gate A.
- **Done:** a development store installs the app and sees a dashboard empty state prompting CSV upload; authenticated navigation works without third-party cookies.

### F2. Store setup and inventory location
- On first run, merchant selects a location from the shop's **active** Shopify locations (legacy/fulfillment-service locations excluded).
- Persist selected Location GID per shop.
- Display selected location on dashboard/settings.
- Apply is blocked until location is set and verified active for that shop.
- **Done:** a store with multiple locations cannot apply until a location is selected, and every inventory query/write uses that location.

### F3. CSV upload and dialect detection
- Accept `.csv` and `.txt` treated as CSV.
- Reject other file types with a Polaris error/banner.
- Persist uploads with Active Storage on **Amazon S3** in production (§2, §F10).
- Enforce configurable technical limits. Initial defaults: maximum 25 MB and maximum 50,000 data rows. Keep these values configurable and test them. Do not describe Pro's unlimited SKU plan as unlimited file size or unlimited row count.
- Implement encoding, delimiter, and header rules in §6.
- Show dialect and warnings.
- Uploads use token-authenticated requests (§2).
- **Done:** corpus files in §12 upload or fail with the expected explicit error and detected dialect.

### F4. Column mapping
- Show headers or positional labels.
- Suggest SKU and Quantity columns using the deterministic alias dictionary and confidence rules.
- Merchant confirms/corrects both fields in one step.
- Merchant names supplier/template.
- Persist mapping and fingerprint.
- **Done:** each corpus file is correctly suggested or manually correctable within 30 seconds; mapping persists.

### F5. Saved mapping reuse
- If a file's mapping fingerprint matches a saved template, apply the mapping and go directly to preview.
- Show a banner naming the saved mapping and a Change action.
- If fingerprint differs, require mapping confirmation.
- **Done:** re-uploading a matching file reaches preview without mapping clicks; changed headers do not silently reuse a mapping.

### F6. SKU matching and variant lookup
- Apply normalization and collision rules in §5.
- Build/refresh the SKU index per §5.4 with freshness and completeness guarantees before matching.
- Match only against the complete index; never treat search as authoritative.
- Persist variant and inventory item IDs for unique matches.
- Check inventory tracking and **active** level at selected location.
- Assign exactly one pre-apply status per row.
- **Done:** corpus produces correct matched, unmatched, ambiguous, and invalid statuses, including duplicate SKUs, normalization collisions, invalid quantities, and no-match cases; incomplete index refresh fails closed.

### F7. Preview before apply
- Show a Polaris table with original CSV SKU, matched product/variant title, variant identifier (appropriately abbreviated), current available quantity, proposed quantity, and status/reason.
- Summary counts: total rows, distinct non-empty SKUs for plan counting, matched, unmatched, ambiguous, invalid.
- Show normalization rules and selected location.
- Persist the exact current Shopify quantity used for compare-and-swap.
- Do not re-fetch and replace this saved quantity at apply (eligibility-only re-check is required; see §4.2).
- Apply disabled if zero eligible matched rows.
- Require explicit confirmation in a modal, including the number of rows and target location.
- Merchant can cancel a staged import.
- **Done:** no code path can reach the inventory mutation without a persisted preview and explicit confirmed apply.

### F8. Apply, batch execution, and sync log
- Apply runs asynchronously through Solid Queue.
- Persist batch state and exact mutation payload before sending.
- Use Shopify compare-and-swap and idempotency rules in §4 (batch size 1 by default; classification table §4.4.4; 2-hour retry cap; 24-hour key window).
- Prevent duplicate job execution using database-level state transitions/locking and persisted idempotency keys.
- Each apply creates a sync log containing: shop, supplier/template, timestamp, acting user where available, API version, target location, normalization rules, counts (attempted, applied, conflict, failed, skipped, likely_applied where used), and per-row outcomes.
- Re-running an apply for the same staged import must not double-write. Rows with terminal outcomes are not written again.
- If Shopify outcome is uncertain, follow §4.4 and stop unsafe retries.
- A forced API failure must record affected rows and leave unrelated rows intact.
- **Done:** development-store test applies exact quantities, demonstrates stale-quantity conflict handling, safe retries, duplicate-job prevention, eligibility re-check, and accurate downloadable logs.

### F9. Exceptions report
- Downloadable CSV includes all unmatched, ambiguous, invalid, conflict, failed, skipped, and relevant reconciled rows.
- Include original CSV row number, original SKU, original quantity value, status, and human-readable reason. Do not include access tokens or unnecessary personal data.
- Show report after apply as a normal result state.
- Downloads must use token-authenticated `fetch` + blob (or short-lived signed URL); never bare unauthenticated links.
- Protect against CSV formula injection in downloadable reports: escape dangerous cells beginning with `=`, `+`, `-`, or `@` as appropriate, without corrupting the stored original values.
- **Done:** merchant can download an accurate report, correct supplier data, and re-import.

### F10. Data retention and deletion
- Retain original uploaded CSV and staged import data for 30 days after the last meaningful user activity on that import.
- Define and persist `last_user_activity_at`. Update it on meaningful user actions (such as opening/reviewing the import, changing mapping, applying, or downloading a report); background polling and automatic retries must not keep data alive indefinitely.
- Purge expired CSVs and staged rows through a scheduled Solid Queue job (**Gate C** implements the scheduler; retention clocks still apply while data exists).
- Retain sync logs (and sync log rows) for up to 12 months from creation **until either** that retention window expires **or** `shop/redact` is received, whichever comes first. The 12-month window is not extended by uninstall.
- On `app/uninstalled` (product-owner Option B, 2026-12-04):
  - Immediately stop new inventory writes; clear offline credentials (access token / refresh token); mark the shop uninstalled so background jobs cannot call Shopify.
  - Mark in-flight `pending` / `sending` / `unknown` SyncBatches as `needs_reconciliation_abandoned`. Do not attempt Shopify reconciliation after token revoke.
  - **Retain** the shop record and its operational, sync, mapping, location, SKU-index, upload and related app data after uninstall until Shopify sends `shop/redact`.
  - **Do not** delete operational data solely because the uninstall webhook was received.
  - Normal retention rules continue to apply while data is retained (30-day CSV/staged activity window; 12-month sync-log window). Uninstall does not reset those clocks and does not promise indefinite retention after uninstall.
- On `shop/redact`: delete **all** remaining shop data covered by the request, including uploads and stored files, staged imports and rows, supplier mappings, location settings, SKU index, sync logs and sync log rows, shop identifiers, and acting-user fields. Complete within Shopify's required window (30 days). Handlers must be **idempotent** and safe under duplicate webhook delivery.
- Acting user identifiers are personal data and are in scope for redaction.
- **Storage (binding):** store uploaded CSVs with Active Storage on **Amazon S3**. Configure credentials via Rails credentials or environment variables (`access_key_id`, `secret_access_key`, region, bucket). Purge corresponding S3 objects when imports expire or shop data is deleted/redacted. Do not use ephemeral local disk in production.
- **Disclosure note:** privacy-policy / App Store text and legal review may still need verification against this retention model; this specification amendment is a product decision, not a compliance certification.
- **Done (Gate B portion):** uninstall clears credentials, stops writes, retains data until redact; `shop/redact` deletes remaining shop data and files idempotently. **Done (Gate C):** scheduled 30-day purge job and full webhook hard-suite.

### F11. Mandatory Shopify webhooks
Implement, register, authenticate, and test:
- `app/uninstalled`
- `customers/data_request`
- `customers/redact`
- `shop/redact`

Requirements:
- Register compliance topics via **`compliance_topics`** in `shopify.app.toml` (the Admin API cannot subscribe to them). Also register `app/uninstalled`.
- Verify webhook HMAC/signature using current Shopify Rails template conventions. **Invalid HMAC must return HTTP 401.**
- On valid delivery: enqueue Solid Queue work and return **2xx quickly** (within Shopify connect/total timeouts).
- Dedupe using **`X-Shopify-Webhook-Id`**. Handlers must be idempotent.
- Delivery order is not guaranteed.
- Still subscribe and acknowledge `customers/data_request` and `customers/redact` even if the app holds no customer/order data (no-op / empty response body as appropriate).
- Store no customer personal data beyond what is strictly necessary.
- Document data storage and deletion in the help page.
- Verify exact current webhook topic names, payloads, timing, and registration requirements in official Shopify docs.
- **Done:** handlers pass tests, are registered correctly, and duplicate deliveries are safe.

Docs: https://shopify.dev/docs/apps/build/compliance/privacy-law-compliance · https://shopify.dev/docs/apps/build/webhooks/verify-deliveries

### F12. Billing and plan enforcement
Product-owner pricing decision:
- Starter: **$19/month**, up to 500 distinct supplier SKUs.
- Growth: **$39/month**, up to 2,000 distinct supplier SKUs.
- Pro: **$79/month**, unlimited supplier SKUs subject to technical file/row limits.

Trial: **14 days**, configured per plan in Shopify App Pricing / Partner Dashboard. App charges bill via the merchant's Shopify invoice; do not claim "no credit card required."

Plan-limit definition:
- Count distinct, non-empty normalized supplier SKU keys in the import using the mapping's active normalization rules.
- Count unmatched, ambiguous, and invalid-quantity rows if they have a non-empty SKU. Duplicate rows with the same normalized key count once.
- Empty SKU rows do not count toward SKU plan limits, but remain visible as invalid rows.
- Enforce plan limits at upload/staging and again immediately before apply.
- Never silently truncate. Refuse the import/apply with a clear message and upgrade path.

Implementation:
- Configure plans and free trial through Shopify App Pricing / Partner Dashboard.
- Determine entitlement with Partner API **`activeSubscription(appId, shopId)`**. Cache on the server; always re-check immediately before apply. Proposed cache TTL: 5 minutes for non-apply paths.
- Store Partner API client credentials as Rails credentials/env (organization-level secret). This is not a new infrastructure service.
- Do not use legacy Billing API charge creation, `APP_SUBSCRIPTIONS_UPDATE` webhooks, `charge_id` redirect params, or `AppSubscription.test` to detect no-charge dev subscriptions.
- Entitlement states:
  - Active subscription (including trial with future `trialEndsAt`): enforce SKU limits for the plan handle.
  - No subscription / null `activeSubscription`: block paid features; redirect to Shopify-hosted plan selection page.
  - Frozen or cancelled: block apply and new staging; show reactivate/upgrade path via hosted plan selection.
  - Expired trial: treat as no active paid entitlement; redirect to plan selection.
  - Downgrade while staged: re-check before apply; if over new limit, refuse apply with upgrade path.
- Plan changes must be available without contacting support (hosted plan page).
- If Partner API credentials cannot be obtained, stop and report before implementing enforcement.

Docs: https://shopify.dev/docs/apps/launch/billing/shopify-app-pricing · Partner API `activeSubscription`

- **Done:** development/public test configuration demonstrates trial behaviour, plan recognition, and correct limit enforcement.

### F13. Onboarding and help
- First-run dashboard explains Upload → Map → Preview → Apply → Reuse in plain language.
- Help page covers normalization defaults, mapping reuse, inventory location, conflicts, exceptions report, retention, and data stored.
- Explain that conflicts require a fresh preview.
- **Done:** a first-time merchant can complete a first import using only the dashboard and help page.

---

## 9. Deferred - backlog only

Do not build before launch:
- Scheduled or recurring sync from saved templates.
- Barcode as an alternative match key.
- Multi-location targeting.
- Cost or price updates.
- Supplier portal or supplier-side uploads.
- Forecasting, reorder points, or purchase orders.
- Multi-user roles and permissions beyond Shopify's existing app access model.
- Public API or outbound webhooks.
- Live SKU-change webhooks to keep the SKU index continuously fresh.
- Fulfillment-service / legacy location targeting.

If a deferred item appears necessary for MVP, stop and flag it. Do not silently implement it.

---

## 10. Out of scope - never build

- Full inventory management, ERP, or WMS.
- Bundles, kits, COGS, or margin reporting.
- Order tracking, shipping, or carrier integration.
- AI/LLM-based column detection or SKU matching.
- Custom payment processing outside Shopify App Pricing.
- SPA frontend, separate API service, or second datastore.
- Non-Rails-8-default background workers.
- Supplier-specific formats as a product feature.
- Automatic inventory activation at a location.
- Automatic conflict resolution.
- Automatic changes to SKUs, product data, or locations.

---

## 11. Data model expectations

Inspect the generated Shopify Rails template first. Reuse its existing shop/session models and naming conventions. Do not create duplicate shop or session models.

Expected domain responsibilities (exact table names may follow repository conventions):

- **Shop:** shop session and Shopify domain; shop-level configuration association.
- **ShopSettings:** selected inventory location GID, location name, verified_at.
- **ShopVariantSku:** per-shop SKU index - variant GID, inventory item GID, raw SKU, normalized key, normalization fingerprint, refresh status/count timestamps.
- **SupplierMapping:** supplier/template name, SKU/Quantity column mapping, header/dialect configuration, normalization rules, fingerprint.
- **Import:** uploaded file reference, detected dialect, mapping reference, lifecycle state, `last_user_activity_at`, counts, preview/apply state.
- **ImportRow:** source row number, original SKU and quantity strings, normalized SKU key, validation/match status, reason, Shopify variant GID, inventory item GID, preview quantity, proposed quantity, final outcome.
- **SyncBatch:** import reference, batch sequence, persisted payload, idempotency key, `reference_document_uri`, API version, state, attempts, `first_sent_at`, response/error metadata.
- **SyncLog:** durable summary and audit metadata for each apply attempt.
- **SyncLogRow** (or equivalent): per-row terminal outcome and reason.

`SyncBatch` states include at least: `pending`, `sending`, `succeeded`, `conflict`, `failed`, `unknown`, `needs_reconciliation`, `needs_reconciliation_abandoned`.

Requirements:
- Add appropriate foreign keys, unique indexes, and database constraints.
- Unique index on `(shop_id, variant_gid)` for the SKU index; index on `(shop_id, normalized_key)`.
- Unique idempotency_key on SyncBatch.
- Use database transactions for state transitions.
- Use explicit state machines or validated enum transitions where useful; do not allow arbitrary state changes.
- Avoid storing access tokens in logs or reports.
- Encrypt sensitive stored values using Rails-supported mechanisms where appropriate.
- Keep original SKU text separate from normalized matching key.

Before implementing the schema, present an ERD or concise relationship summary and obtain approval.

---

## 12. Synthetic CSV test corpus - required before beta

Maintain fixtures and expected outcomes for at least these cases:

1. Clean minimal: `SKU,Price,Quantity`.
2. Messy headers: `Supplier Article No.,Available Qty,Wholesale Price` with inconsistent casing and spacing.
3. No header row (positional mapping).
4. Semicolon-delimited European export.
5. Tab-delimited.
6. UTF-8 with BOM.
7. Windows-1252 with accented supplier names; must trigger encoding notice.
8. Leading-zero SKUs (`00123` vs `123`), with normalization off and on.
9. Exact duplicate SKU in the same file; all affected rows ambiguous.
10. Two distinct SKUs colliding after an enabled normalization rule; all affected rows ambiguous.
11. SKUs with no matching Shopify variant; appear in exceptions report.
12. Quoted fields containing commas and embedded newlines.
13. Empty quantity cells and negative or decimal quantities; invalid, never zero.
14. Extra trailing columns and blank rows at end.
15. Single-column file; warning, no guessed mapping.
16. Headerless file whose first SKU is numeric-looking with leading zeros.
17. Header detection uncertain; merchant confirmation required.
18. Malformed quoted CSV; explicit parse error.
19. Same supplier name but changed header fingerprint; saved mapping must not auto-apply.
20. Multiple Shopify variants with same normalized SKU; ambiguous.
21. Variant not tracked for inventory; ineligible and not written.
22. Variant not stocked at selected location / inactive level only; ineligible and not written.
23. Zero quantity; valid and written as zero.
24. Stale inventory quantity between preview and apply; conflict, no overwrite.
25. Network timeout after mutation submission; exact idempotent retry, no duplicate write.
26. Duplicate Solid Queue job delivery; no duplicate write.
27. Partial/mixed batch response; per-row outcomes correctly reconciled according to actual Shopify response semantics (multi-row only if enabled after tests; otherwise N/A with batch size 1).
28. File-size and row-count limits.
29. Expired import purge.
30. Duplicate webhook delivery and shop redaction.
31. Incomplete SKU index refresh fails closed (no matching on partial index).
32. Eligibility fails between preview and apply (deactivated location or inactive level) → skipped/invalid, no write.
33. HTTP 200 + INTERNAL_SERVER_ERROR / THROTTLED treated as unknown/transient with same-key retry.
34. Quantity above 1_000_000_000 → invalid.

Every fixture must have expected encoding, delimiter, header decision, mapping, normalized keys, statuses, and report outcome. Shopify integration tests must run against a development store or controlled test environment. Unit tests with mocked responses do not replace the critical development-store tests for inventory mutation semantics.

When a real merchant file exposes a general parser failure, add a sanitized fixture to the corpus and fix the general case. Never add supplier-specific parsing branches.

---

## 13. Engineering and security rules

- Preview is sacred: no inventory write without a persisted preview and explicit confirmed apply.
- Compare-and-swap is mandatory for every inventory quantity write.
- Idempotency is mandatory for every inventory mutation request.
- Never auto-resolve ambiguous, invalid, or conflicting rows.
- Treat external API calls as failure-prone.
- Use bounded retries and Shopify GraphQL cost-aware throttling.
- Use Solid Queue for async apply and purge work.
- Use database-level safeguards against duplicate jobs and concurrent applies.
- Use current Shopify OAuth, session, HMAC, and webhook conventions.
- Validate upload file type, size, encoding, and parser errors. Treat uploaded content as untrusted.
- Protect against CSV formula injection in downloadable reports.
- Authorize every import, mapping, location, and report against the current shop. Never trust a shop ID supplied by the browser.
- Do not expose internal IDs, access tokens, raw exception traces, or other shops' data.
- Use Polaris Web Components (`polaris-2.js`) and Hotwire only for UI.
- UI copy must be clear to a store operator, not a developer.
- Every apply creates a persisted, queryable, downloadable sync log.
- Tests are mandatory for F3–F12 and the complete corpus.
- Add structured logs for jobs and Shopify requests, excluding secrets and sensitive file contents.

---

## 14. Definition of Done for MVP

On a fresh Shopify development store:

1. App installs and renders embedded in Shopify Admin without relying on third-party cookies.
2. Merchant selects a target inventory location.
3. Every corpus file reaches the expected parse/mapping result or explicit expected error.
4. Saved mapping is reused only when the fingerprint matches.
5. Duplicate and colliding SKUs are all marked ambiguous; SKU index completeness is enforced.
6. Preview persists the exact quantity used for compare-and-swap.
7. Apply changes only eligible matched variants at the selected location; eligibility re-check runs before write.
8. Stale quantities become conflicts and are not overwritten.
9. Retried or duplicate jobs do not double-write.
10. Uncertain network outcomes are handled with the same persisted idempotency key and payload.
11. Failed, skipped, and conflicting rows appear accurately in logs/reports.
12. App Pricing plans/trial and plan-limit enforcement work through Partner API `activeSubscription`.
13. Required webhooks are registered (including `compliance_topics`), authenticated (401 on bad HMAC), idempotent, and tested.
14. Retention and deletion jobs work; `shop/redact` deletes sync logs.
15. All required automated tests pass.
16. A manual end-to-end test on a development store is recorded.

---

## 15. Milestone gates and reporting

No calendar timeline. Work is organized into gates.

### Gate 0 - Repository and technical validation
- Inspect repository, Rails version, Shopify app template, storage configuration, deployment assumptions, current dependencies, test setup, and API version support.
- Verify official Shopify docs for inventory mutation, idempotency, App Home iframe, Polaris Web Components, App Pricing entitlements, webhooks, and GraphQL throttling.
- Present architecture, ERD, unresolved decisions, and implementation plan.
- Incorporate independent review C1-C8 into this specification before Gate A.
- Do not implement product features until the product owner approves Gate 0 / revised spec revisions.

### Gate A - Foundation and ingestion
- F1–F5 complete (including cookieless auth, polaris-2.js, expiring tokens, webhook TOML stubs).
- Corpus cases 1–8 and 14–19 pass.
- Embedded app, location setup, upload, dialect detection, mapping, fingerprint, and saved mapping reuse work.
- Configure Active Storage with Amazon S3 before enabling production-path uploads (dev/test may use local Disk/`test`).

### Gate B - Matching, preview, and apply
- F6–F9 complete (SKU index, eligibility re-check, batch size 1, idempotency classification).
- Full corpus passes including cases 31–34.
- Apply and sync log validated on a development store with real inventory data.
- Compare-and-swap, idempotency, uncertain outcomes, and duplicate job delivery validated.

### Gate C - Operations and monetization
- F10–F13 complete.
- Webhooks, purge jobs, App Pricing via Partner API, trial, and plan enforcement tested.
- Data retention/deletion verified including redact.

### Gate D - Beta readiness
- Beta feedback addressed.
- Regression suite green.
- Security review complete.
- Listing assets and help content ready.

At the end of every gate, report:
- What shipped.
- Files/modules changed.
- Tests run and exact results.
- Development-store checks completed.
- What remains untested.
- Deferred work.
- Risks and scope pressure.
- Decisions requiring product-owner approval.

Do not move to the next gate without approval.

---

## 16. Required implementation workflow

For each gate:

1. Break the gate into small, independently testable tasks.
2. Present the task list and dependencies.
3. Implement one task at a time.
4. Write tests alongside implementation, not at the end.
5. Run focused tests after each task.
6. Run the full relevant suite before marking the gate complete.
7. Review security, data integrity, and failure handling.
8. Report the result and wait for approval.

Do not:
- Generate the entire app in one large code-generation step.
- Replace working code without understanding it.
- introduce unrelated refactors.
- install dependencies speculatively.
- weaken or delete tests to make the suite pass.
- claim success based on code inspection alone.
- change this specification without explicit approval.

---

## 17. Official Shopify documentation to verify

Use current official documentation and the exact version targeted by the app. Prefer versioned URLs for Admin API (**2026-10**). Start with:

- App Home: https://shopify.dev/docs/apps/build/app-home
- Polaris 2 / CDN versioning: https://shopify.dev/docs/api/app-home/latest/web-components/versioning · https://shopify.dev/docs/apps/build/app-home/polaris2
- GraphQL Admin API: https://shopify.dev/docs/api/admin-graphql/2026-10
- `inventorySetQuantities`: https://shopify.dev/docs/api/admin-graphql/2026-10/mutations/inventorySetQuantities
- `InventorySetQuantitiesInput`: https://shopify.dev/docs/api/admin-graphql/2026-10/input-objects/InventorySetQuantitiesInput
- Inventory quantities and states (reasons, inactive levels): https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states
- Idempotent requests: https://shopify.dev/docs/api/usage/idempotent-requests
- Implementing idempotency: https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency
- Shopify App Pricing: https://shopify.dev/docs/apps/launch/billing/shopify-app-pricing
- Billing overview: https://shopify.dev/docs/apps/launch/billing
- Partner API `activeSubscription`: https://shopify.dev/docs/api/partner
- Privacy / compliance webhooks: https://shopify.dev/docs/apps/build/compliance/privacy-law-compliance
- App Store requirements: https://shopify.dev/docs/apps/launch/shopify-app-store/app-store-requirements

These URLs are starting points, not permission to use `latest` blindly when a pinned version exists.

---

## 18. Product decisions already made

Do not reopen these unless a technical blocker makes them impossible:

- Product positioning: format-agnostic supplier CSV mapping and safe inventory writer.
- Matching key: SKU via durable per-shop index (not search-authoritative uniqueness).
- Quantity operation: absolute set of `available` (not `on_hand`).
- Mutation `reason`: `correction`.
- Mutation `referenceDocumentUri`: `gid://stock-mapper/SyncBatch/{id}` (namespace subject to final app handle).
- MVP mutation batch size: 1.
- Default normalization: trim, collapse internal whitespace, case-insensitive.
- Leading-zero and dash stripping: optional and off by default.
- Preview before every apply; eligibility-only re-check before write.
- One selected **active** inventory location per shop; legacy/fulfillment-service locations excluded from MVP.
- No automatic conflict retry; sale between preview and apply → conflict → fresh preview.
- Saved mappings per shop and supplier/template.
- No AI-based CSV mapping or SKU matching.
- Rails 8, PostgreSQL, Hotwire, Polaris Web Components via **`polaris-2.js`**.
- Shopify GraphQL Admin API only, pinned **2026-10**.
- Shopify App Pricing with Partner API `activeSubscription`.
- Prices: $19 / $39 / $79 monthly.
- 14-day trial via App Pricing plan configuration.
- CSV/staged data retention: 30 days after last meaningful user activity.
- Sync logs retention: up to 12 months from creation or until `shop/redact`, whichever comes first; uninstall retains data until redact (Option B).
- Downloads: token-authenticated `fetch` + blob (MVP).
- Durable uploaded-file storage: **Amazon S3** via Active Storage.
- Deferred features remain deferred.

---

## 19. Ambiguity protocol

When something is not covered:

1. Choose the option that preserves the four-layer architecture and preview-before-write rule.
2. Choose the option that adds no new infrastructure, gem, framework, or external service.
3. Prefer the simplest implementation that preserves data integrity.
4. Record the decision and tradeoff.
5. If the decision changes product behaviour, billing, inventory safety, data retention, or scope, stop and ask the product owner.
6. If Shopify documentation is unclear or contradictory, stop and present the exact uncertainty and official source. Do not guess.

Never resolve ambiguity by expanding scope. Never silently weaken a safety requirement.

---

## 20. Current agent task status

Gate 0 inspection and C1-C8 specification revision are complete in this document.

**Do not write application code, install dependencies, run migrations, or start Gate A until the product owner explicitly approves.**

Before Gate A:
1. Confirm any remaining product-owner decisions listed outside this document's §18.
2. Present Gate A task breakdown for approval.
3. Scaffold only after approval.
4. Wire Active Storage to Amazon S3 as part of foundation/upload work (F3); do not invent an alternate provider.

When Gate A is approved, implement F1–F5 only, following §15 and §16.
