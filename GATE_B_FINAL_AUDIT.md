# Gate B Final Audit (Re-audit after remediation)

**Date:** 2026-12-04  
**Authority:** `PRODUCT_SPEC.md` (F10 amended Option B)  
**Prior audit defects addressed:** C1, H1, H2, H3 (applicable corpus), M1, C2  
**Baseline HEAD:** `dfcd7aba1f33f31dba81c3d75e29a5cfe858e7bf` (Gate A; Gate B still uncommitted)  
**Method:** Code + tests re-inspected after remediation. Suite: `bin/rails test`.  
**Git:** No commit or push performed.

## Suite evidence

```text
122 runs, 397 assertions, 0 failures, 0 errors, 0 skips
```

---

## Finding status

### C1 — Import-wide stop after `needs_reconciliation` — **PASS**

- `Inventory::ApplyRunner` sets `@halt_reconciliation` and breaks the eligible-row loop (`app/services/inventory/apply_runner.rb`).
- Import state becomes `needs_reconciliation` (not `applied`).
- `Import#can_apply?` is false while uncertain (`app/models/import.rb`).
- Fresh preview required from `needs_reconciliation` before apply.
- **Test:** `test/services/inventory/apply_runner_test.rb` — `needs_reconciliation on first rowhalts remaining eligible rows` (second row not mutated; key/payload unchanged; `can_apply?` false).

### H1 — HTTP 401 real serialized refresh — **PASS**

- Classifier: HTTP 401 → `:auth_refresh`; 429 → `:transient`; 5xx → `:unknown`.
- Runner refreshes once via `token_refresher` or `Shop#with_lock` + `perform_token_refresh!`; same payload/key retry; second 401/refresh failure → terminal `failed` (not eight unknown loops).
- **Tests:** `http 401 refreshes token once then same-key retries`; `http 401 refresh failure is terminal without eight retries`.

### H2 — ApplyJob single-flight — **PASS**

- `Import#claim_apply_job!` / `release_apply_job_claim!` with unique `apply_lock_token` (`db/migrate/20261204120000_add_apply_lock_token_to_imports.rb`).
- `Inventory::ApplyJob` returns if claim fails.
- **Tests:** `test/jobs/inventory/apply_job_test.rb` duplicate delivery while lock held → one runner; exclusive claim.

### H3 — Applicable corpus 1–28, 31–34 — **PASS** (with documented N/A / deferred)

Fixtures: `test/fixtures/files/corpus/`. Tests: `test/corpus/gate_b_corpus_test.rb` + existing apply/matcher/dialect suites.

| Cases | Status |
|---|---|
| 1–26, 28, 31–34 | Covered by corpus/unit/apply tests |
| 27 | **N/A** (batch size 1) — documented in corpus README |
| 29–30 | **Gate C deferred** — purge scheduler / full webhook hard-suite |

### M1 — SyncLog API version — **PASS**

- Sole create path sets `api_version: ShopifyApp.configuration.api_version`.
- **Test:** apply success asserts `result.sync_log.api_version == "2026-10"`.

### C2 — F10 Option B uninstall + redact — **PASS** (Gate B scope)

- Spec amended (`PRODUCT_SPEC.md` F10); `docs/DATA_RETENTION.md` added.
- `AppUninstalledJob` / `Shop#mark_uninstalled!`: clear credentials, abandon uncertain batches, **retain** data.
- `ShopRedactJob` + `Shops::Redactor`: purge uploads, destroy shop; duplicate redact no-op.
- **Tests:** `app_uninstalled_job_test`, `shop_redact_job_test`.
- **Note:** Privacy/App Store legal review not claimed. Scheduled 30-day purge remains Gate C.

---

## Inventory safety invariants — **PASS**

| Check | Evidence |
|---|---|
| Preview never mutates inventory | Mutation only in `MutationClient` / ApplyRunner |
| CAS = saved preview qty | ApplyRunner payload + tests |
| Same-key retry; no new key on uncertainty | Halt + reuse tests |
| No further writes after unresolved uncertainty | C1 test |
| Duplicate ApplyJob no double runner | H2 test |
| Conflict terminal | Existing conflict test |

---

## Performance limitations (unchanged; no benchmarks)

Full index pages in memory; long `shop.with_lock` for swap+match; matcher per-row updates; eligibility one GraphQL call per matched row; sequential apply. **Do not claim 50k-row fitness without measurements.** Bulk ops / larger mutation batches not in scope.

---

## Development-store checks

| Item | Status |
|---|---|
| Prior live apply/conflict on forge-app | Historical (pre-remediation); not re-run this session |
| Post-remediation live apply / 401 refresh / redact | **Not completed** this session |

---

## Gate C remaining

- Scheduled 30-day CSV/staged purge (case 29)
- Full webhook HMAC/dedupe hard-suite beyond current jobs (case 30)
- Billing / entitlements (F12)
- Help-page customer-facing privacy copy if App Store requires more than `docs/DATA_RETENTION.md`

---

## Owner decisions closed

- Uninstall = Option B (spec amended).
- Corpus = complete 1–28 + 31–34; 27 N/A; 29–30 deferred.

## Unresolved blockers

None for Gate B commit recommendation from a **spec/safety** perspective, contingent on product-owner review of the working tree (still **no commit** until you approve).

---

## Final recommendation

**Approve commit of Gate B working tree after your review** (do not push until you say so). This re-audit finds mandatory Gate B audit items PASS with 29–30 deferred and 27 N/A as required.

---

*No commit or push was performed during remediation or re-audit.*
