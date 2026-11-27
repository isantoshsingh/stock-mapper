# Gate A Completion Report - Technical Handover for Gate B Review

**Product:** SKU-Based Inventory CSV Updater (Stock Mapper)  
**Repository:** `/Users/santosh/ror/daa/apps/stock-mapper`  
**Report date:** 2026-11-27 (updated after mandatory pre-Gate-B fixes)  
**Author role:** Senior technical engineer (implementation handover)  
**Spec authority:** `PRODUCT_SPEC.md`  
**Scope:** Gate A (F1-F5) only. No Gate B code was written. Inventory matching, preview, and writes remain absent.

---

## Executive verdict

**READY FOR GATE B PENDING OWNER REVIEW OF THIS UPDATED REPORT**

Mandatory pre-Gate-B fixes from the 2026-11-26 review have been implemented and covered by automated tests. Automated suite: **46 runs, 136 assertions, 0 failures** (executed 2026-11-27).

Remaining non-blocking / ops items: live Chrome Incognito cookieless smoke still needs a human on a development-store tunnel; AWS bucket encryption / public-access / IAM still require AWS provisioning; Active Record Encryption for Shopify tokens assessed but **not** enabled.

---

## Fixes completed (this update)

| # | Mandatory fix | Status |
|---|---|---|
| 1 | Full-file CSV parsing; remove silent 2 MB ceiling; enforce 25 MB + 50k rows; avoid retaining all rows in memory | **Done** |
| 2 | Header confirmation promotes first logical CSV row; refresh headers/samples/fingerprint; corpus 17 tests | **Done** |
| 3 | Encoding + delimiter merchant overrides (persist, validate, re-parse) | **Done** |
| 4 | Restore webhook subscriptions in `shopify.app.toml` (relative `/webhooks`, not localhost URLs) | **Done** |
| 5 | Tests for size/row limits, corpus 14 & 17, shop tenant isolation, upload authz / file access | **Done** |
| 6 | Cookieless/incognito smoke: Bearer upload path implemented; live Incognito run documented as blocked pending tunnel | **Partial** (code ready; live Admin Incognito not observed this session) |
| 7 | Deterministic fingerprint reuse (`Mappings::Reuse`) | **Done** |
| 8 | AR encryption assessment for offline tokens | **Documented** (`docs/TOKEN_ENCRYPTION_ASSESSMENT.md`) - no storage change |
| 9 | S3 security review (configured vs AWS provisioning) | **Documented** (`docs/AWS_S3_CONFIGURATION.md`) |

---

## 1. Files changed

### Application code

- `app/services/imports/dialect_detector.rb` - full-file bounded read; streaming row count; early row-limit fail; encoding/delimiter/header overrides; removed `MAX_READ_BYTES`
- `app/services/imports/header_confirmer.rb` - re-opens Active Storage blob and re-parses with confirmed header flag
- `app/services/imports/dialect_override.rb` - **new** merchant override + re-parse service
- `app/services/imports/creator.rb` - uses deterministic `Mappings::Reuse`
- `app/services/mappings/reuse.rb` - **new** deterministic fingerprint match selection
- `app/controllers/imports_controller.rb` - `update_dialect`; header confirm redirects via shared post-ingest flow
- `config/routes.rb` - `patch :update_dialect`
- `app/views/imports/show.html.erb` - encoding/delimiter override UI; authenticated forms
- `app/views/imports/new.html.erb` - Bearer multipart upload via Stimulus
- `app/views/imports/mapping.html.erb` - authenticated form controller
- `app/javascript/controllers/authenticated_upload_controller.js` - **new**
- `app/javascript/controllers/authenticated_form_controller.js` - **new**
- `shopify.app.toml` - restored `[[webhooks.subscriptions]]` with relative `uri = "/webhooks"`

### Docs

- `docs/AWS_S3_CONFIGURATION.md` - configured vs ops provisioning (encryption, public access, IAM, downloads)
- `docs/TOKEN_ENCRYPTION_ASSESSMENT.md` - **new** AR Encryption compatibility + migration risks
- `docs/COOKIELESS_SMOKE_TEST.md` - **new** procedure + execution record
- `GATE_A_COMPLETION_REPORT.md` - this update

### Tests

- `test/test_helper.rb` - shared upload helper + Shopify auth stubs for integration tests
- `test/fixtures/shops.yml` - added shop `two` for isolation tests
- `test/services/imports/dialect_detector_test.rb` - size/row limits, corpus 14, overrides, no 2 MB constant
- `test/services/imports/creator_test.rb` - size/row limit enforcement at create
- `test/services/imports/header_confirmer_test.rb` - **new** corpus 17
- `test/services/imports/dialect_override_test.rb` - **new**
- `test/services/mappings/reuse_test.rb` - **new** deterministic reuse
- `test/controllers/imports_controller_test.rb` - **new** authz + tenant isolation + upload

### Migrations

**None.** No schema changes in this fix set.

---

## 2. Implementation summary (post-fix)

### F1: Shopify app installation and authentication

| Field | Detail |
|---|---|
| Status | **Partial → improved** |
| What changed | CSV upload and pre-mapping forms now send `Authorization: Bearer` via App Bridge `shopify.idToken()`. Webhook TOML stubs restored. |
| Remaining | Live Chrome Incognito Admin smoke still needs human execution on a CLI tunnel (`docs/COOKIELESS_SMOKE_TEST.md`). |
| Key files | `authenticated_upload_controller.js`, `authenticated_form_controller.js`, `shopify.app.toml`, `docs/COOKIELESS_SMOKE_TEST.md` |

### F2: Location selection and persistence

Unchanged from prior Gate A implementation. Still complete for Gate A scope.

### F3: CSV upload and storage

| Field | Detail |
|---|---|
| Status | **Complete for Gate A parsing/limits** |
| What changed | Silent 2 MB analysis ceiling removed. Detector reads up to configured max bytes, streams CSV records to count rows without retaining all rows, enforces `max_data_rows`, keeps only preview/sample rows. Merchant encoding/delimiter overrides validate + re-parse + persist. |
| Limits | Defaults remain 25 MB / 50,000 data rows via `STOCK_MAPPER_MAX_UPLOAD_BYTES` / `STOCK_MAPPER_MAX_DATA_ROWS`. |

### F4: Dialect detection / mapping

| Field | Detail |
|---|---|
| Status | **Complete for Gate A** (header confirmation fixed) |
| What changed | `HeaderConfirmer` re-parses the stored blob with `has_header_override`, recalculates headers, samples, estimated rows, suggestions, and fingerprint. |

### F5: Mapping reuse

| Field | Detail |
|---|---|
| Status | **Complete for Gate A** (deterministic reuse) |
| What changed | `Mappings::Reuse.find_for` selects `order(updated_at: :desc, id: :asc)` among fingerprint matches with valid columns. Used by Creator, HeaderConfirmer, and DialectOverride. |

---

## 3. Architecture (unchanged four layers)

| Layer | Gate A status |
|---|---|
| 1 Dialect + ingestion | Present and fixed for full-file limits |
| 2 Mapping suggestion + confirmation | Present; header confirm + dialect overrides |
| 3 Staging + preview | **Absent** - no Shopify inventory writes |
| 4 Apply + report | **Absent** |

No Gate B matching/preview/apply code was added. Inventory safety requirements were not weakened.

---

## 4. Webhooks

`shopify.app.toml`:

```toml
[webhooks]
api_version = "2026-10"

  [[webhooks.subscriptions]]
  topics = [ "app/uninstalled" ]
  compliance_topics = [ "customers/data_request", "customers/redact", "shop/redact" ]
  uri = "/webhooks"
```

- Relative URI (not localhost absolute URL). Shopify resolves against the deployed / tunnel application URL.
- Runtime handlers remain in `config/initializers/shopify_app.rb` + jobs (`AppUninstalledJob`, compliance stubs).
- Compliance redact jobs remain stubs (Gate C / F11 completeness) - registration restored for Gate A requirement.

---

## 5. Security / ops documentation

### Token encryption (item 8)

See `docs/TOKEN_ENCRYPTION_ASSESSMENT.md`.

- Current: plaintext `shopify_token` / `refresh_token`.
- AR Encryption is compatible with `shopify_app` attribute access **if** keys exist on every process.
- Migration risk: enabling `encrypts` without dual-read breaks existing plaintext rows.
- **Not enabled** in this fix set (assessment only, per request).

### S3 (item 9)

See `docs/AWS_S3_CONFIGURATION.md`.

| Control | In app config? | Needs AWS provisioning? |
|---|---|---|
| Production Active Storage `:amazon` | Yes | Bucket + credentials |
| SSE encryption | Not set in `storage.yml` | Enable bucket default SSE |
| Block public access | Not enforceable in Rails | Enable on bucket |
| IAM least privilege | Documented | Create role/user |
| Authenticated uploads | Yes (`EnsureHasSession`) | - |
| Authenticated downloads | N/A in Gate A UI | Required when reports land |

---

## 6. Test evidence

### 6.1 Execution (this report)

```text
Command: bundle exec rails test
Date: 2026-11-27
Result: 46 runs, 136 assertions, 0 failures, 0 errors, 0 skips
Framework: Rails Minitest (+ mocha)
```

### 6.2 Tests added / extended

| File | Coverage |
|---|---|
| `dialect_detector_test.rb` | Corpus 14 blank/trailing columns; max rows; max bytes; no `MAX_READ_BYTES`; full row count; overrides; uncertain headers |
| `creator_test.rb` | Max upload bytes; max data rows |
| `header_confirmer_test.rb` | Corpus 17 confirm yes/no |
| `dialect_override_test.rb` | Persist/re-parse; invalid delimiter |
| `reuse_test.rb` | Deterministic multi-match selection; creator path |
| `imports_controller_test.rb` | Unauthenticated upload redirect; shop-scoped create/show/confirm_header; cross-shop 404 |

### 6.3 Corpus Gate A (1-8, 14-19)

| # | Case | Status after fixes |
|---|---|---|
| 1 | Clean minimal | Covered |
| 2 | Messy headers | Covered |
| 3 | No header | Covered |
| 4 | Semicolon | Covered |
| 5 | Tab | Covered |
| 6 | UTF-8 BOM | Covered |
| 7 | Windows-1252 | Covered |
| 8 | Leading-zero SKUs | Flags only (normalization is Gate B) |
| 14 | Trailing columns / blank rows | **Covered** |
| 15 | Single-column | Covered |
| 16 | Headerless numeric leading zeros | Partial (headerless numeric) |
| 17 | Uncertain header confirmation | **Covered** (confirmer + detector) |
| 18 | Malformed quotes | Covered |
| 19 | Changed fingerprint | Covered |

### 6.4 Cookieless smoke

Documented in `docs/COOKIELESS_SMOKE_TEST.md`. Live Incognito Admin run was **not** completed in this session (no CLI tunnel / Admin session available to the agent). Bearer upload/form controllers are in place for that test.

---

## 7. Remaining risks and blockers

### Blockers for declaring F1 fully Done

1. **Live cookieless/Incognito smoke** still needs a human on `shopify app dev` + Chrome Incognito. Procedure is written; result not yet green.

### Non-blocking before Gate B coding (recommended)

2. Provision AWS bucket with SSE + block public access + IAM before shared/staging uploads.
3. Decide later whether to encrypt Shopify tokens (assessment ready; migration not started).
4. Compliance webhook job bodies remain stubs until Gate C / F11.
5. Fingerprint index remains non-unique by design (multiple supplier names may share structure); reuse is now deterministic but not unique-constrained.

### Explicit non-claims

- No inventory matching, preview, or `inventorySetQuantities` writes exist.
- Production S3 upload was not executed against a live bucket in this session.
- Webhook HMAC 401 behaviour was not newly integration-tested here (engine verification unchanged).
- Gate B must not start until product owner approves this updated report.

---

## 8. Final recommendation

### Decision: **READY FOR GATE B AFTER OWNER APPROVAL**

Mandatory functional gaps called out in the prior review (2 MB parse ceiling, header confirmer, dialect overrides, webhook TOML, limit/isolation tests, deterministic reuse) are fixed and green in the suite. Remaining items are ops/documentation/live-smoke follow-ups that do not reintroduce bad headers or incomplete row analysis into Gate B inputs.

**Stop here. Do not start Gate B until this report is reviewed and approved.**

---

*End of updated Gate A completion report.*
