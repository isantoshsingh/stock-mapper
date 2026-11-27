# Independent architecture review: PRODUCT_SPEC.md (SKU-Based Inventory CSV Updater)

Reviewed: /workspace/PRODUCT_SPEC.md, all 698 lines. Docs checked on 26 Nov 2026 (IST) against the Admin API at **2026-10 (latest stable)**.
`§`/`L` = spec section and line. Each finding cites shopify.dev. Anything I couldn't confirm in official docs is marked **UNVERIFIED**.

---

## Correct in spec (no change needed)
- **API version.** §2 L68 pins 2026-10, which is the latest stable version, supported until 16 Oct 2027. https://shopify.dev/docs/api/usage/versioning
- **Compare-and-swap (CAS) on inventory writes.** The spec matches the 2026-04+ contract:
  - `changeFromQuantity` is required, never `null`, and the old `compareQuantity`/`ignoreCompareQuantity` fields aren't used (§4.1 L104–107).
  - `name: available` (L103) is one of only two accepted values.
  - https://shopify.dev/docs/api/admin-graphql/latest/mutations/inventorySetQuantities · https://shopify.dev/docs/api/admin-graphql/latest/input-objects/InventorySetQuantitiesInput
- **The preview quantity is the CAS value, and a stale value is never retried automatically** (§4.2 L112–120). This is the race the docs' compare-and-swap section is meant to stop. https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states#compare-and-swap
- **Idempotency key handling.**
  - `@idempotent` is required (L108).
  - The key is saved before sending and reused on timeout or retry (§4.4 L133–138). This matches "persist first" and "reuse the same key after timeout".
  - The spec doesn't assume multi-row writes are atomic (L140–141).
  - https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency
- **SKU matching.** Exact comparison in the app, values escaped, search tokens never trusted (§5.4 L187–188). This is needed because a search on an invalid field returns *all* results, and special characters must be escaped. https://shopify.dev/docs/api/usage/search-syntax
- **No automatic activation** (L127, §10 L429), **GraphQL only** (L67), **Shopify App Pricing rather than legacy billing** (L70, L389–391).
- **Webhook topic list** (§F11 L360–363) and **idempotent handlers** (L367). https://shopify.dev/docs/apps/build/compliance/privacy-law-compliance
- **Scopes.** Reading `Location` works with `read_inventory` (or `read_locations`), so no extra scope is needed for location reads. https://shopify.dev/docs/api/admin-graphql/latest/objects/Location

---

## Critical issues (ranked)

### C1. SKU lookup can't prove a match is unique. Risk: writing to the wrong variant (DATA CORRUPTION)
**Spec:**
- §5.1 L158–160: compare case-insensitively.
- §5.2 L167–168: optional rules to remove leading zeros or dashes.
- §5.3 L177: ambiguous if more than one variant matches.
- §5.4 L187: query with Shopify search, then compare exactly in the app.
- L193: don't load everything into memory.

**Why it's wrong:**
- Shopify SKUs are **case-sensitive** and can repeat (`InventoryItem.sku`, `duplicateSkuCount`).
- In search, `:` matches differently for tokenized and non-tokenized fields.
- The optional rules compare normalized keys, but Shopify stores the raw SKU. A search for the normalized key `123` or `AB12` won't reliably find `00123` or `AB-12`.
- So the step "query Shopify, then compare in the app" can **miss a second variant** whose SKU normalizes to the same key. The row then looks like a unique match and gets written, when L177 says it should be `ambiguous`.
- §5.3 promises a whole-shop uniqueness guarantee that search-based candidate lookup can't deliver.
- Connection pagination also stops at **25,000 objects**, and the spec allows 50,000-row files (L289) with "unlimited" SKUs on Pro (L377). For bigger catalogues Shopify points to bulk operations.

**Sources:** https://shopify.dev/docs/api/admin-graphql/latest/objects/InventoryItem · https://shopify.dev/docs/api/usage/search-syntax · https://shopify.dev/docs/api/usage/pagination-graphql · https://shopify.dev/docs/api/usage/bulk-operations/queries

### C2. Batch idempotency rules contradict each other when a multi-row batch gets a CAS conflict (DATA CORRUPTION / stuck rows)
**Spec:**
- §4.4 L134: one key per logical batch.
- L135: a retry reuses the same key and exact payload, and never gets a new key.
- L137: conflicts aren't retried.
- §F8 L337: rows with a final outcome aren't written again.

**Why it's wrong:**
- If one row in a multi-row `inventorySetQuantities` call is stale, the other rows' outcome depends on whether the call is atomic. The mutation reference doesn't document that (**UNVERIFIED**).
- To write the other rows you have to send a *different* payload. Reusing the key would return `IDEMPOTENCY_KEY_PARAMETER_MISMATCH`, so a **new key is required**. That directly contradicts L135, "never generate a new key".
- The spec doesn't say when non-conflicting rows of a rejected batch may be grouped into a new batch, or what status they hold until then.
- If the coding agent follows L135 literally, those rows stay stuck forever. If it "fixes" this by changing the payload under the old key, every attempt fails.

**Sources:** https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency (sections "When to generate a new key" and `IDEMPOTENCY_KEY_PARAMETER_MISMATCH`)

### C3. Retry and error handling in §4.4 misses Shopify's actual failure signals (DATA CORRUPTION in records; possible duplicate writes)
**Spec:** §4.4 L136–139, §F8 L333–334.

1. **Internal errors come back as HTTP 200.** L136 only mentions "HTTP 5xx". Shopify usually returns `INTERNAL_SERVER_ERROR` inside `errors[]` with **HTTP 200**, and `THROTTLED` also arrives as a 200. For a mutation, `INTERNAL_SERVER_ERROR` has to be treated as an **unknown outcome** (same key), not as failed or permanent. https://shopify.dev/docs/api/admin-graphql#rate-limits
2. **Idempotency errors are missing from the classification.**
   - `IDEMPOTENCY_CONCURRENT_REQUEST` arrives in `userErrors`. Under L137 it could be filed as a "permanent validation error", but the docs say to **retry it with the same key**.
   - `IDEMPOTENCY_KEY_PARAMETER_MISMATCH` means there's a bug. It should go to `needs_reconciliation`, not be retried.
   - https://shopify.dev/docs/apps/build/apis/graphql-admin/implementing-idempotency
3. **The 24-hour key window isn't mentioned.**
   - Keys only protect retries for 24 hours. Solid Queue backoff and any manual "resume" after `needs_reconciliation` (L139) must happen well within that window, or the request runs as a new operation.
   - After 24 hours, CAS becomes the only protection. A resend of a write that already succeeded comes back as `CHANGE_FROM_QUANTITY_STALE` and gets recorded as a **conflict even though it was applied**. That makes the sync log and exceptions report wrong (§F8 L336, §F9).
   - If proposed quantity equals preview quantity, CAS can't catch the resend at all.
4. **Replayed responses aren't exact.** A cached replay is rebuilt from current database state and can differ from the original response. Per-row outcomes from a replay must not overwrite a final outcome. (Same source.)
5. **Token expiry looks like a permission error.**
   - New public apps must use **expiring offline tokens**, which last 60 minutes. A 401 or `ACCESS_DENIED` part-way through an apply could be filed under "permanent permission errors" (L137), which fails the batch even though nothing ran.
   - Token refresh must be **serialized per shop** across Solid Queue workers.
   - https://shopify.dev/docs/apps/build/authentication-authorization/implement-token-exchange · https://shopify.dev/changelog/posts/expiring-offline-access-tokens-required-for-public-apps-april-1-2026 · App Store requirement 3.1.2: https://shopify.dev/docs/apps/launch/shopify-app-store/app-store-requirements

### C4. At 2026-10, writing to an unstocked or inactive location doesn't fail. It silently creates an unsellable level (DATA CORRUPTION)
**Spec:**
- §4.3 L124 and L127: no usable level means `invalid`, with no activation.
- §4.2 L116: don't re-fetch before writing.
- §4.5 L147 and §F2 L283: the location is verified once.

**Why it's wrong:**
- From 2026-04, quantity mutations "**can create an inactive InventoryLevel and store the quantity**". The item isn't sellable there until it's activated. Before 2026-04 these calls failed with `ITEM_NOT_STOCKED_AT_LOCATION`.
- Eligibility is checked only at preview. If the item is deactivated at that location between preview and apply, the write can come back as success while the stock is unsellable. The log shows "applied" and the merchant is misled.
- Whether CAS catches this (does an inactive level's `available` still equal the preview value?) is **UNVERIFIED**.
- Read literally, L116 also stops the agent from doing *any* read before apply, including an eligibility-only check.
- Locations:
  - `locations` returns only active locations by default (`includeInactive`).
  - Fulfillment-service locations need `includeLegacy`.
  - `Location.isActive` and `deactivatedAt` exist.
  - L147 checks only "belongs to that shop", not "still active at apply time".

**Sources:** https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states · https://shopify.dev/docs/api/admin-graphql/latest/queries/locations · https://shopify.dev/docs/api/admin-graphql/latest/objects/Location · https://shopify.dev/docs/api/admin-graphql/latest/objects/InventoryItem (`inventoryLevel(locationId, includeInactive)`, `tracked`)

### C5. Retention rules contradict each other (compliance)
**Spec:**
- §F10 L352: keep sync logs for 12 months.
- L353: `app/uninstalled` deletes "...and other app data".
- L354: `shop/redact` deletes all shop data.
- §F8 L336: sync logs store the "acting user".

**Why it's wrong:**
- `shop/redact` arrives **48 hours after uninstall** and asks you to erase that store's data, with 30 days to complete it.
- So sync logs can't be kept for 12 months after an uninstall, and L353 vs L352 is ambiguous about whether logs get deleted on uninstall itself.
- The "acting user" is staff personal data held for 12 months. It must be covered by redaction.

**Missing requirements:**
- The compliance topics must be declared through **`compliance_topics` in `shopify.app.toml`**. The Admin API can't subscribe to them.
- An invalid HMAC **must return 401**, or the app is rejected in review.
- Acknowledge with 2xx within Shopify's 1-second connect / 5-second total timeout, so enqueue to Solid Queue.
- Dedupe on **`X-Shopify-Webhook-Id`**, not Event-Id.
- Ordering and delivery aren't guaranteed.

**Also unhandled:** `app/uninstalled` arriving while an apply is in progress. The token is revoked, so batches in an "unknown" state can't be reconciled and need a defined final state.

**Sources:** https://shopify.dev/docs/apps/build/compliance/privacy-law-compliance · https://shopify.dev/docs/apps/build/webhooks/verify-deliveries · https://shopify.dev/docs/apps/build/webhooks/subscribe · https://shopify.dev/docs/apps/build/webhooks/best-practices

### C6. Plan enforcement: the open question in the spec has a documented answer, and some states are missing (blocks Gate C)
**Spec:** §F12 L390–392 (stop if entitlement can't be determined), §2 L70, §17 L626.

**What the docs say:**
- The documented mechanism is the **Partner API `activeSubscription(appId, shopId)`**. It returns the plan item handles, `trialEndsAt`, and the billing cycle.
- After **28 Apr 2026**, App Pricing **no longer sends `APP_SUBSCRIPTIONS_UPDATE` webhooks** or a `charge_id`.
- `AppSubscription.test` is `false` for no-charge dev-store subscriptions, so it can't identify them.
- Merchants without a subscription are sent to the hosted plan selection page.

**Missing from the spec:**
- What happens with no subscription, a frozen or cancelled subscription, an expired trial, or a downgrade while a large import is staged. L385's re-check before apply covers the last one only if plan state is fresh.
- How Partner API credentials (organization level) are stored and cached. That's a new secret, though not new infrastructure.

**Other notes:**
- Plan changes must be possible without contacting support (App Store requirement 1.2.3).
- The spec's §17 URL `/launch/billing/shopify-app-pricing` is **UNVERIFIED**. The page I read is `/docs/apps/launch/billing/managed-pricing`, titled "Shopify App Pricing".
- L379, "no credit card required": app charges go on the merchant's Shopify invoice, so the wording doesn't apply. The trial length is set per plan in the Partner Dashboard.

**Sources:** https://shopify.dev/docs/apps/launch/billing/managed-pricing · https://shopify.dev/docs/apps/launch/billing · https://shopify.dev/docs/apps/launch/shopify-app-store/app-store-requirements

### C7. Embedded authentication with server-rendered Hotwire has gaps (app review rejection / broken features)
**Spec:** §2 L62–65, §F1 L275, §F9 (CSV download), §13 L512.

1. **No third-party cookies.** The embedded app "must function properly without relying on third-party cookies or local storage", including incognito Chrome (requirement 1.1.1). Rails cookie sessions, CSRF tokens, and flash inside the iframe can fail. The spec doesn't say how forms and CSRF get authenticated.
2. **File downloads don't carry the token.** App Bridge adds the ID token **only to `fetch()` calls** to your app's domain. Plain `<a href>` downloads of the exceptions CSV and sync log (§F9, §13 L519) and file uploads that don't go through `fetch` get no `Authorization` header.
3. **Polaris version and script order.**
   - L64 says "current stable Polaris Web Components". **Polaris 2.0 went stable on 22 Oct 2026**, while `polaris.js` stays on 1.x permanently. The spec should name `polaris-2.js`, or the agent may load 1.x.
   - Order is: the `shopify-api-key` meta tag, then `app-bridge.js` as the first parser-blocking script (no `async`, `defer`, or `type="module"`), then Polaris. This interacts with the Rails importmap and layout head.
4. **Expiring offline tokens** (3.1.2) aren't mentioned. See C3.5.

**Sources:** https://shopify.dev/docs/apps/launch/shopify-app-store/app-store-requirements · https://shopify.dev/docs/api/app-home/apis/resource-fetching · https://shopify.dev/docs/apps/build/app-home/polaris2 · https://shopify.dev/changelog/posts/polaris-cdn-2-0-is-now-stable · https://shopify.dev/docs/api/app-home/latest/web-components/versioning

### C8. Required mutation fields left unspecified (minor, but the agent will guess)
- **`reason`** (L109): the spec says "required reason" but gives no value. It must be one of the documented reasons, for example `correction` or `cycle_count_available`.
- **`referenceDocumentUri`** (L109): the spec says only "identifying this app/import". Docs prefer GID format, `gid://<app>/<Entity>/<id>`. Using one per *batch* makes Shopify inventory history usable for reconciliation (L139).
- **Batch size** (§F8 L332): input arrays are capped at **250**, and one query can't cost more than 1,000 points.
- **Out-of-range quantity** (L126): the spec never defines the range. Shopify's maximum quantity is **UNVERIFIED**.

**Sources:** https://shopify.dev/docs/apps/build/orders-fulfillment/inventory-management-apps/manage-quantities-states · https://shopify.dev/docs/api/admin-graphql/latest/input-objects/InventorySetQuantitiesInput · https://shopify.dev/docs/api/usage/limits · https://shopify.dev/docs/apps/build/apis/graphql-admin/rate-limits

---

## Recommended corrections (smallest change to each existing rule, no new scope)
1. **C1, uniqueness.** Change §5.4 so uniqueness comes from a per-shop index of `variant GID → raw SKU → normalized key`, stored in Postgres. Build it with a bulk query, or with pagination when the catalogue is under 25,000 variants, and normalize in Rails with the import's rules. Don't use search hits as the source of uniqueness. This satisfies L193 (nothing held in memory). Bulk queries have to be enabled in the Dev Dashboard, which isn't new infrastructure.
2. **C2, batches.** Default to **one inventory item per mutation**, which L141 already allows, until a dev-store test proves how multi-row calls behave. Also state that rows left over from a batch with a definite rejection are resent only as a **new logical batch with a new key**, keeping their original preview `changeFromQuantity`. A batch whose outcome is unknown never gets re-batched.
3. **C3, error table.** Add an explicit classification:
   - Top-level `INTERNAL_SERVER_ERROR` / `THROTTLED`, network errors, and 5xx: unknown or transient, retry with the same key.
   - `IDEMPOTENCY_CONCURRENT_REQUEST`: retry with the same key.
   - `IDEMPOTENCY_KEY_PARAMETER_MISMATCH`: `needs_reconciliation` and alert.
   - `CHANGE_FROM_QUANTITY_STALE`: conflict.
   - 401 or expired token: refresh (one refresh per shop at a time), then retry with the same key.
   - Cap automatic retries well under 24 hours.
   - During reconciliation, record "current quantity equals proposed" as "likely applied", not "conflict".
4. **C4, eligibility re-check.** Clarify L116: just before applying, re-check *eligibility* only: the location is still active, the item is `tracked`, and the level is active (`includeInactive: false`). Never replace the saved compare value. Rows that fail become `invalid` or `skipped`. Decide whether fulfillment-service locations (`includeLegacy`) can be selected.
5. **C5, retention.** Reconcile L352, L353 and L354: say exactly what `app/uninstalled` deletes and that `shop/redact` deletes everything, sync logs included. Add `compliance_topics` in TOML, 401 on bad HMAC, enqueue-then-2xx, dedupe on `X-Shopify-Webhook-Id`, and a final state for applies interrupted by uninstall.
6. **C6, billing.** Resolve §F12's stop condition with the Partner API `activeSubscription` (cached on the server, re-checked at staging and before apply). Define behaviour for no subscription, frozen, cancelled, and expired trial (redirect to the hosted plan selection page). Remove reliance on `test`, `charge_id`, and `APP_SUBSCRIPTIONS_UPDATE`. Fix the §17 URL.
7. **C7, embedded auth.** Name `polaris-2.js` and the script order. Require token-based authentication, not cookies, for every request. Specify how authenticated CSV downloads and uploads work, for example `fetch` plus a blob, or a short-lived signed URL. Require expiring offline tokens with per-shop serialized refresh.
8. **C8, fields.** Fix the `reason` value (likely `correction`) and a per-batch GID `referenceDocumentUri`. Cap batch size at 250 or fewer. Define the valid quantity range.

---

## Unresolved technical questions
1. Is a multi-row `inventorySetQuantities` call atomic when one row is stale, and does the response give per-row outcomes? The example returns `quantityAfterChange: null`. Only a dev-store test can answer this (L140 already requires one).
2. Does CAS reject a write to an item whose level went inactive after preview, or does it write into the inactive level?
3. How long after a SKU edit does it show up in `sku:` search? Not documented in anything I read. C1's index approach avoids depending on it.
4. Can adjustments be looked up by `referenceDocumentUri` for reconciliation, or only seen in admin history? **UNVERIFIED.**
5. With Turbo Drive, does App Bridge's patched `fetch` reliably authenticate Turbo visits and form submissions? How do Rails CSRF and flash work without third-party cookies? Does Turbo's head merging keep `app-bridge.js` as the first blocking script? None of this is documented, so test it at Gate A.
6. Partner API rate limits and caching freshness for `activeSubscription`, how the shop ID maps, and where the Partner API token is stored.
7. **Product semantics (not a scope change).** Setting `available` leaves `committed` units on top, because `on_hand` is the sum of `available`, `committed`, `reserved`, and others. Is supplier quantity meant to be sellable stock (`available`, as decided in §18) or physical stock (`on_hand`)? The product owner should confirm. Shopify also says to use set-mutations only when the app is the source of truth for that quantity.
8. On a busy store, any sale between preview and apply causes a conflict under L114–119. Is that conflict rate acceptable within the 5-minute goal (L51)?
9. Does `customers/redact` / `customers/data_request` apply when the app has no customer or order scopes? You must still subscribe and return 200 either way.

---

## Overall readiness verdict
**Not ready for full implementation. Gate 0 and Gate A can start; Gate B and Gate C are blocked.**

This is a well-disciplined spec. It already gets compare-and-swap, mandatory idempotency, preview-first writes, no auto-activation, and API version pinning right, and those are the hardest parts.

Gate B (matching and apply) can't start safely until these are fixed in the spec:
- C1: uniqueness can't be proven through search.
- C2: the batch key rules contradict each other.
- C3: error classification ignores HTTP-200 errors, idempotency error codes, the 24-hour window, and token expiry.
- C4: at 2026-10, writes to inactive levels succeed silently.

Gate C can't pass app review until C5 (retention contradiction and webhook requirements), C6 (entitlement via the Partner API) and C7 (cookieless embedded auth, downloads, Polaris 2) are fixed. Each one is a narrow clarification, not a rewrite.
