# Stock Mapper: Code Review Report

- **Date:** 2026-11-27
- **Scope:** The whole app, both the committed Gate A code (`dfcd7ab`) and the uncommitted Gate B work: `app/`, `config/`, `db/`, JS controllers, and tests. Shopify template code was read too, but findings in it are listed only where it affects app behaviour.
- **Baseline:** `bin/rails test` gives 65 runs, 206 assertions, 0 failures. None of the defects below is covered by a test.
- **Method:** Each candidate finding was checked a second time before it went into this report, in one of three ways:
  - **[V-run]** Reproduced by running a script against the test database. The scripts are throwaway and live outside the repo.
  - **[V-src]** Confirmed by reading the gem or library source that the behaviour depends on (shopify_app 23.0.3, shopify_api 16.4.0, stimulus 3 / stimulus-rails 1.3.4, Rails 8.1.4).
  - **[V-code]** Confirmed by tracing the app code path end to end.
- Candidates that could not be confirmed were left out. One example is whether Polaris `<s-button>` sets `event.submitter`.
- No code was changed.

Severity: **Critical**, **High**, **Medium**, **Low**, **Nit**.

---

## Critical

### C1. Deleting an import or shop after any apply fails with a foreign-key violation, so uninstall cleanup never completes
- **Files:** `app/models/import.rb:22-24`, `app/models/shop.rb:8-12`, `app/jobs/app_uninstalled_job.rb:18-23`, `db/schema.rb:270,274`
- `Import has_many :import_rows, dependent: :destroy` is declared before `sync_logs` and `sync_batches`. Rails therefore deletes `import_rows` first.
- `sync_batches.import_row_id` and `sync_log_rows.import_row_id` have FK constraints that point at those rows, so PostgreSQL rejects the delete.
- `Shop#destroy` cascades into `Import#destroy` and fails the same way.
- **Consequences:**
  - `AppUninstalledJob` raises after it has already run `update_all` on the batches (that statement is not in a transaction).
  - The shop row, its access token and all of its data stay behind after uninstall.
  - `ShopRedactJob` is an empty block (`app/jobs/shop_redact_job.rb:17-18`), so the GDPR `shop/redact` webhook never removes the data either. `GATE_B_COMPLETION_REPORT.md` §9 defers the redact job bodies to Gate C, but until then nothing else cleans this up.
- **Verification [V-run]:** Built a shop → import → import_row → sync_log → sync_batch graph and called `shop.destroy` and `import.destroy`. Both raised `PG::ForeignKeyViolation: update or delete on table "import_rows" violates foreign key constraint ... on table "sync_batches"`.

### C2. An HTTP error during apply aborts the whole run, strands the batch in `sending`, and lets a re-apply send the same row with a new idempotency key
- **Files:** `app/services/inventory/mutation_client.rb:47`, `app/services/inventory/apply_runner.rb:51-53,39-42`
- shopify_api raises `ShopifyAPI::Errors::HttpResponseError` for any non-2xx response. That includes 5xx, 401, and 429 (with the default `tries: 1`). See `shopify_api/clients/http_client.rb:104-109`.
- `MutationClient` only rescues network and timeout errors. The exception reaches the method-level `rescue StandardError` in `ApplyRunner#call`, which:
  - leaves the batch in `sending` with `attempts=1`
  - leaves `row.apply_outcome` as nil, so the row still counts as eligible
  - puts the import back to `preview_ready` (and `apply_confirmed_at` stays set)
  - never finalizes the `SyncLog` (no `finished_at`, no rows)
- Clicking Apply again makes a **new** `SyncBatch` with a **new** UUID key for the same row, even though the previous attempt's outcome is unknown.
- This breaks PRODUCT_SPEC §4.4.4, which says HTTP 5xx means "unknown → same key + same payload retry" and HTTP 401 means "auth refresh then same-key retry". It also breaks §4.4.3: "Unknown batches: never mint a new key."
- `OutcomeClassifier` never sees an HTTP 5xx or 401, so those statuses never get the spec's handling. Its `:auth_refresh` branch still fires for `ACCESS_DENIED` that arrives in a 200 response body, but nothing in that branch refreshes the token before retrying.
- **Knock-on effect:** In that `preview_ready` state, a POST to `preview` runs `RowStager#call`, whose `delete_all` on `import_rows` hits the same FK constraint as C1. The import then goes to `matching_failed` permanently and shows a raw PG error.
- **Verification [V-run]:**
  - Used a mutation client stub that raises `HttpResponseError(503)`. Result: `state=preview_ready batch_state=sending attempts=1 row_outcome=nil still_eligible=true`.
  - Knock-on effect: a re-preview after that failed apply gave `state=matching_failed err=PG::ForeignKeyViolation ... "import_rows" ...`.
  - **[V-src]** `ShopifyAPI::Clients::Graphql::Client#query` defaults to `tries: 1`, so a 429 also raises immediately.

---

## High

### H1. The import is stuck in `applying` forever when the apply-time location check fails
- **Files:** `app/services/inventory/apply_runner.rb:18-24`, `app/controllers/imports_controller.rb:109-114`, `app/controllers/imports_controller.rb:119`
- The controller sets `state: "applying"` before it enqueues the job.
- `ApplyRunner#call` has early `return failure(...)` paths that do not reset the state: location inactive, missing preview, and a `Locations::Fetcher::ShopifyQueryError` that `location_still_active?` turns into `false`. These returns sit outside the `rescue`.
- `ApplyJob` ignores the result.
- The UI then shows "Apply in progress" forever. Cancel is not offered in `applying`, and nothing re-runs the job.
- **Verification [V-run]:** With a location client stub that returns `[]`: `success=false err=Selected location is no longer active ... state_after=applying`.

### H2. Apply has no atomic state transition, so a double submit runs two ApplyRunners
- **Files:** `app/controllers/imports_controller.rb:104-114`, `app/jobs/inventory/apply_job.rb:9-12`
- `can_apply?` is checked in memory, then `update!(state: "applying")` runs with no condition. Two concurrent requests (a double click, or two tabs) can both pass the check and enqueue two jobs.
- `ApplyJob` and `ApplyRunner` take no lock and do no compare-and-set on state. Each runner creates its own `SyncLog` and its own batch (with its own key) for the same rows.
- `changeFromQuantity` limits the damage. If the first runner already wrote the row, the second write gets `CHANGE_FROM_QUANTITY_STALE` and the row is recorded as `conflict` even though it was applied. Both runners also write their own `SyncLog`, so the counts are duplicated and contradict each other. Inventory is not double-counted.
- This breaks PRODUCT_SPEC §4.4.6: "Prevent duplicate job execution using database-level state transitions/locking."
- Also in this area: the guard at `apply_runner.rb:18` uses `||`, so any import with `apply_confirmed_at` set passes it, whatever its state is.
- **Verification [V-code].**

### H3. The preview job is enqueued inside a DB transaction while enqueue-after-commit is off
- **Files:** `app/services/imports/creator.rb:32-50` (calls `maybe_reuse_mapping!` → `PreviewEnqueuer.call` inside `ActiveRecord::Base.transaction`), `config/environments/production.rb:53-54`
- `ActiveJob::Base.enqueue_after_transaction_commit` is `false`.
- In production, Solid Queue writes to a separate `queue` database, so the job is committed and visible before the import row commits. In development, the `:async` adapter runs the job on another thread straight away.
- A worker can therefore run `Import.find(id)` before the commit and get `RecordNotFound`. `ApplicationJob` has no retry, so the preview is never built.
- This path is the normal "same supplier uploads again" flow, where a saved mapping is reused.
- **Verification [V-run]:** `rails runner` prints `[:eatc, false]`. The code path was confirmed by reading it.

### H4. Preview runs synchronously inside the web request and makes one Shopify call per row
- **Files:** `app/controllers/imports_controller.rb:88-96`, `app/services/imports/preview_builder.rb:34-54`, `app/services/imports/eligibility_checker.rb:30-46`
- `POST /imports/:id/preview` (the "Retry preview build" button) calls `PreviewBuilder` inline in the request. That covers:
  - the full catalogue `productVariants` pagination (100 per page)
  - staging every CSV row
  - one `inventoryItem` GraphQL request per matched row, up to 50,000 rows
- A realistic catalogue or CSV will exceed Puma and Shopify-admin request timeouts. The background job already exists, but this endpoint does not use it.
- **Verification [V-code].**

### H5. GraphQL throttling is not handled during preview, so rows are wrongly marked invalid or the whole preview fails
- **Files:** `app/services/imports/eligibility_checker.rb:61-64`, `app/services/skus/index_refresher.rb:98`
- Shopify returns `THROTTLED` as HTTP 200 with `errors[]`.
- `EligibilityChecker#evaluate` turns any `errors` into `{ok: false}`. The row is then saved as `status: "invalid"` with the reason "Inventory eligibility query failed." That is a silent false negative: the merchant sees good SKUs as invalid and they are left out of apply.
- At apply time, `recheck_row!` marks the same rows `skipped`.
- `IndexRefresher` raises on any `errors`, so a throttled page fails the whole preview.
- PRODUCT_SPEC §5.4.1 says "Handle GraphQL cost-based throttling during index build".
- **Verification [V-run]** for the refresher: a throttled client stub raises "SKU index refresh failed: Throttled". **[V-code]** for the eligibility path.

---

## Medium

### M1. Preview holds a DB transaction and the shop row lock for the whole Shopify catalogue download
- **Files:** `app/services/imports/preview_builder.rb:34-47`, `app/services/skus/index_refresher.rb:43-50`
- `@shop.with_lock` opens a transaction with `SELECT ... FOR UPDATE` on `shops`. Inside it, the code does:
  - every paginated GraphQL call (network I/O)
  - `delete_all` and `insert_all` of the index
  - row staging
  - one `update!` per row in the matcher
- For a large shop this keeps a transaction open for minutes. It also blocks any other writer on that `shops` row, including shopify_app's token refresh (`refresh_token_if_expired!` takes `with_lock` on the same row).
- If the transaction rolls back, a Shopify access token refreshed inside it (when `with_shopify_session` auto-refreshes) is rolled back too, so the DB keeps the old token pair. **[PLAUSIBLE]** This only matters if the shop uses expiring offline tokens; the schema has the `expires_at` and `refresh_token` columns for that.
- **Verification [V-code]** and **[V-src]** (`shopify_app` `ShopSessionStorage#with_shopify_session` → `refresh_token_if_expired!` → `with_lock`).

### M2. The record of a failed SKU-index refresh is rolled back, despite the code comment saying otherwise
- **Files:** `app/services/skus/index_refresher.rb:36-57`, `app/services/imports/preview_builder.rb:34-47`
- `IndexRefresher` assumes it is not already inside a transaction. It says it writes `status: "failed"` "outside the lock transaction so a raised error cannot roll back" that row.
- In practice it is always called from inside `PreviewBuilder`'s `@shop.with_lock`. The nested `with_lock` joins the outer transaction, and the re-raised `Error` rolls back the outer transaction.
- Both the `create!` of the refresh row and the `failed` update are lost, so there is no audit trail of failed refreshes.
- Also, the `unless refresh.complete?` branch at `preview_builder.rb:41-43` can never run: the refresher either returns a complete refresh or raises.
- **Verification [V-run]:** Running inside an outer `with_lock` with a throttled client stub, `SkuIndexRefresh.where(shop:).pluck(:status)` was `[]` afterwards.

### M3. Cancel and concurrent previews race with an in-flight preview
- **Files:** `app/services/imports/preview_builder.rb:57-71`, `app/controllers/imports_controller.rb:118-125`, `app/views/imports/show.html.erb:17-24`
- `cancel` is allowed while the import is `matching`. When the in-flight preview finishes, `PreviewBuilder` sets `state: "preview_ready"` without checking for cancellation. The cancelled import comes back and can be applied.
- The "Retry preview build" button is shown while `matching` is still running, so a second preview can start alongside the job.
- The shop lock serializes only refresh, staging and matching. `EligibilityChecker` and the final counts run outside the lock. Run A can therefore update or count rows that run B has just deleted and re-inserted, and A can publish `preview_ready` with counts from half-processed rows before B finishes.
- **Verification [V-code].**

### M4. The location settings form sends no session token, so saving a location fails in the cookieless embedded flow
- **Files:** `app/views/settings/locations/show.html.erb:15`, compared with the other forms that use `data-controller="authenticated-form"`
- The form is submitted natively (or by Turbo) with no `Authorization: Bearer` header and no `id_token` parameter.
- Turbo Drive is loaded (`application.js`), so it sends the form with `fetch` and no `Authorization` header.
- Under `new_embedded_auth_strategy`, a request with no `Authorization` header gets a redirect from `TokenExchange#respond_to_invalid_shopify_id_token`:
  - When `embedded?` is true, it goes to the bounce page, built from `request.path` and the query parameters only.
  - Otherwise it goes to `redirect_to_embed_app_in_admin`.
  - Either way it is a GET, so the PATCH body is lost.
- The location is never saved, and apply stays blocked.
- `docs/COOKIELESS_SMOKE_TEST.md` lists every authenticated form except this one.
- **Verification [V-src]:** `shopify_app-23.0.3/lib/shopify_app/controller_concerns/token_exchange.rb:90-121`.

### M5. Replacing the whole document after a non-redirect response disconnects Stimulus, so the next submit goes out without auth
- **Files:** `app/javascript/controllers/authenticated_form_controller.js:44-46`, `app/javascript/controllers/authenticated_upload_controller.js:79-82`
- On a 422 re-render (a mapping validation error or an upload error), the code calls `document.documentElement.replaceWith(parsedDoc.documentElement)`.
- The Stimulus `Application` watches the original `document.documentElement` (`stimulus.js:2093`). After the swap, the new form has no controller attached.
- Scripts from the parsed document are inert, so App Bridge, the importmap and Stimulus are not loaded into the new markup either.
- The merchant's corrected resubmission is a plain form post with no Bearer token, and it fails the same way as M4.
- **Verification [V-src].**

### M6. Delimiter detection falls back to comma for many valid files
- **File:** `app/services/imports/dialect_detector.rb:205-231`
- Any record whose field count is 1 or less disqualifies a delimiter, and so does any difference in field counts. The sample is a raw `byteslice(0, 64KB)`. Three cases fail:
  - **Blank lines** anywhere, including trailing blank lines from Excel exports. A semicolon file becomes one column called "Column A", with blank lines counted as data rows.
  - **A multibyte character split at byte 65,536.** The slice is invalid UTF-8, every delimiter scores -1, and the result is comma.
  - **A quoted multi-line field crossing byte 65,536.** Detection falls back to comma, and the full parse then **rejects the whole upload** as "Malformed CSV: Illegal quoting in line 2."
- **Verification [V-run]:** Results for each case:

  | Case | Result |
  |---|---|
  | `"SKU;Qty\nA1;5\nB2;7\n\n\n"` | `delim="," headers=["Column A"] rows=5` |
  | Clean semicolon file (control) | `delim=";"` |
  | Multibyte split at the boundary | `delim=","` |
  | Quoted field crossing the boundary | `err="Malformed CSV: Illegal quoting in line 2."` |

### M7. Header confirmation accepts a missing value and skips the confirmation step
- **Files:** `app/controllers/imports_controller.rb:40-41`, `app/services/imports/header_confirmer.rb:7-31`, `app/services/imports/dialect_detector.rb:135`
- If `has_header` is absent (for example, the submit button's name and value were not sent), `ActiveModel::Type::Boolean.cast(nil)` returns `nil`.
- `DialectDetector` treats `nil` as "no override" and auto-detects again. `HeaderConfirmer` then sets `state: "awaiting_mapping", has_header: nil`, so the gate the merchant was supposed to answer is skipped.
- **Verification [V-run]:** `HeaderConfirmer.new(import, has_header: nil).call` gives `["awaiting_mapping", nil]`.

### M8. Apply retries do not follow the spec's backoff rules and give up after about 6 seconds; the reconciliation path does not exist
- **File:** `app/services/inventory/apply_runner.rb:153-160,191-196`
- Backoff is `min(0.05·2^(n-1), 2.0)` seconds with no jitter and no use of the throttle restore rate, capped at 8 attempts. That is 5.15 seconds of sleep in total, plus request time.
- PRODUCT_SPEC §4.4.4 and §4.4.5 call for restore-rate backoff with jitter, bounded by a **2-hour** wall-clock cap. Under real throttling, rows go to `needs_reconciliation` within seconds even though Shopify executed nothing.
- No code ever sets the `likely_applied` outcome, and nothing reconciles `needs_reconciliation` rows (§4.4.5). Those outcomes are terminal dead ends.
- **Verification [V-code].**

### M9. The matcher loads the entire shop SKU index into Ruby objects and updates rows one at a time
- **File:** `app/services/imports/matcher.rb:16-58`
- `.group_by(&:normalized_key)` builds an ActiveRecord object for every variant in the shop.
- Each CSV row then gets its own `update!`. That is up to 50,000 UPDATE statements, and duplicate rows are updated a second time, all inside the shop lock transaction from M1. Rails skips the uniqueness query when `row_number` has not changed, so there is no extra SELECT.
- A query limited to the CSV's distinct normalized keys, plus bulk updates, would do the same work.
- **Verification [V-code].**

### M10. No bulk-operation path for large catalogues
- **File:** `app/services/skus/index_refresher.rb`
- PRODUCT_SPEC §5.4.1 requires Admin bulk operations for catalogues above the 25,000-object pagination limit. Only cursor pagination is implemented.
- The `bulk_operation_id` column is never written.
- This gap is already acknowledged in `GATE_B_COMPLETION_REPORT.md` §9 (Medium, "Not done"). It is listed here for completeness, not as a new discovery.
- **Verification [V-code]** against the spec text. The Shopify-side limit itself was not re-checked.

---

## Low

### L1. Apply writes to the location saved with the preview, even if the merchant has changed the location since
- **Files:** `app/services/inventory/apply_runner.rb:30,64,94`, `app/models/import.rb:41-51`
- `can_apply?` only checks that *some* location is configured. The writes use `preview_location_gid`.
- The confirmation text shows the preview location, so this is visible to the merchant. Still, after a settings change the app writes somewhere other than the "selected location" that §4.5 describes.
- Apply should be blocked when the preview location and the current setting differ.
- **Verification [V-code].**

### L2. Saving a template under an existing supplier name silently overwrites that template
- **Files:** `app/services/imports/mapping_applier.rb:28-43`, `app/services/imports/preview_builder.rb:82-88`
- The code uses `find_or_initialize_by(name:)` and then overwrites the fingerprint, columns, dialect and normalization rules.
- A different supplier file saved under the same name replaces the first supplier's template.
- `sync_normalization_flags!` re-reads the shared mapping on every preview. Re-previewing an older import can therefore pick up normalization rules that a later import saved.
- **Verification [V-code].**

### L3. `Shop#setting` can race on first access
- **File:** `app/models/shop.rb:18-20`
- `shop_setting || create_shop_setting!`: two concurrent first requests can both try to insert. The unique index `index_shop_settings_on_shop_id` then raises `RecordNotUnique` and the request returns a 500.
- **Verification [V-code].**

### L4. The exceptions CSV escapes only `= + - @`
- **File:** `app/services/imports/exceptions_report.rb:44-49`
- OWASP's CSV-injection guidance also lists leading tab (`\t`) and carriage return (`\r`). Those cells pass through unchanged.
- **Verification [V-run]:** `escape("\t=cmd")` returns `"\t=cmd"`.

### L5. Labels for header-less files with more than 26 columns become punctuation
- **File:** `app/services/imports/dialect_detector.rb:293-295`
- `(65 + index).chr` produces "Column [", "Column \\", "Column ]", "Column ^" and so on.
- **Verification [V-run]** with a 30-column file.

### L6. Duplicate header names always resolve to the first matching column
- **Files:** `app/services/imports/row_stager.rb:89-90`, `app/services/imports/mapping_applier.rb:68-71`, `app/services/mappings/reuse.rb:15`
- Mappings are stored by header text. If two columns share a name (for example two "Qty" columns, or several blank headers), `headers.index` always picks the first, and the UI cannot select the second.
- **Verification [V-code].**

### L7. Raw exception messages are shown to merchants
- **Files:** `app/services/imports/preview_builder.rb:76-77`, `app/services/inventory/apply_runner.rb:51-53`
- `rescue StandardError => e` saves `e.message` (PG errors, Shopify client errors) into `error_message`, which `show.html.erb:28` renders.
- This leaks internals such as constraint names and SQL fragments, and swallows programming errors that should reach error tracking.
- **Verification [V-code].**

### L8. `SyncLog` and `SyncLogRow` are only written at the very end of a run
- **File:** `app/services/inventory/apply_runner.rb:198-226`
- If a run aborts (C2, H1) or the process dies, the sync log has no rows, no counts and no `finished_at`.
- Rows are also created one at a time with `create!` (N inserts).
- **Verification [V-code].**

---

## Nit

- **N1.** `ImportRow.row_number` counts data rows only, so with a header row, row 1 is line 2 of the file (`row_stager.rb:22-23`). The exceptions report column "row_number" will not match spreadsheet line numbers unless that is documented.
- **N2.** `Inventory::ApplyRunner::API_VERSION = "2026-10"` (`apply_runner.rb:6`) duplicates `ShopifyApp.configuration.api_version` and will drift when that config is bumped.
- **N3.** Template leftovers:
  - `ProductsController` has no route.
  - `app/javascript/lib/flash_messages.js` and `shopify_app.js` are pinned but never imported, and they use the legacy App Bridge.
  - `hello_controller.js` is unused.
  - The session cookie key is `"_example_session"` (`config/initializers/session_store.rb:5`).
  - `CustomersDataRequestJob` and `CustomersRedactJob` have empty `with_shopify_session` blocks.
- **N4.** `app/views/home/index.html.erb:26` still says "Preview and apply inventory (coming in Gate B)".
- **N5.** `HomeController` includes `ShopifyApp::EmbeddedApp` again and sets `layout "embedded_app"` again, both of which `AuthenticatedController` already does. `ImportsController` and `Settings::LocationsController` repeat the layout as well.
- **N6.** `show.html.erb:35` limits preview rows to 200 with no pagination and no indication that rows are hidden.

---

## Second review pass (corrections)

Every finding was checked again against source and gem code.

**Changed:**
- **C2:** The first version said the `:auth_refresh` branch could never run. That was wrong: `ACCESS_DENIED` can arrive in a 200 body, so the branch does run. Only HTTP-status 401 and 5xx skip the classifier. The re-preview foreign-key knock-on effect is now reproduced by a script, not just traced in code.
- **H2:** The first version said "If proposed equals current, the write simply happens twice". That was misleading: the duplicate is a harmless no-op. The real cost is the false `conflict` outcome and the duplicate `SyncLog`.
- **H3:** Re-checked against the Rails 8.1 source. The decision comes only from `ActiveJob::Base.enqueue_after_transaction_commit` (default `false`). Solid Queue's adapter method `enqueue_after_transaction_commit?` (which returns `true`) is no longer consulted. The finding stands.
- **M4:** The redirect path is now stated more precisely (Turbo `fetch`, then bounce page or re-embed). The conclusion is unchanged.
- **M8:** The backoff total was corrected from "about 6 s" to 5.15 s.
- **M9:** Removed the claim that each `update!` runs a uniqueness `SELECT`. Rails skips that query when the attribute is unchanged.
- **C1 and M10:** Noted that `GATE_B_COMPLETION_REPORT.md` already defers or acknowledges the redact job bodies and the bulk-operation path.

**Re-confirmed unchanged:** H1, H4, H5, M1, M2, M3, M5, M6, M7, L1–L8, N1–N6.

## Test gaps worth noting

The current suite does not test any of the following:
- `Import` or `Shop` destroy once sync batches exist (C1)
- HTTP-error responses from the mutation client (C2)
- location failure inside `ApplyRunner` (H1)
- concurrent or duplicate apply (H2)
- throttled responses in `EligibilityChecker` or `IndexRefresher` (H5)
- blank lines or the 64 KB boundary in `DialectDetector` (M6)
- `HeaderConfirmer` with `nil` (M7)
- `Settings::LocationsController`, which has no controller test at all

---

# Round 2: Review of the coding agent's fixes (2026-11-28)

- **Scope:** The working tree after the coding agent's fix pass. This includes the owner's change that keeps the shop on uninstall for analytics: `Shop#mark_uninstalled!` sets `uninstalled_at` and clears the token instead of deleting the shop.
- **Method:** `/code-review` was run at medium and then high effort. The results were merged and duplicates removed.
- **Verification:**
  - **R2-1** was reproduced with a script against the test database **[V-run]**.
  - **R2-2, R2-3 and R2-5** were checked by hand against the app code and the shopify_app 23.0.3 source **[V-code]/[V-src]**.
  - The rest come from the reviewer agents. Their descriptions were checked against the files, but they were not reproduced.
- **Line numbers** were corrected against the current files. The agents' raw output had some wrong ones (for example `show.html.erb:595` and `shop.rb:316`).
- No code was changed.

## Critical

### R2-1. Saving a mapping with either normalization checkbox unticked returns a 500 (bug from Gate A, still present)
- **Files:** `app/controllers/imports_controller.rb:80-81`, `app/views/imports/mapping.html.erb:44,48`, `app/services/imports/mapping_applier.rb:36-37,51-52`
- An unticked checkbox sends no parameter. `ActiveModel::Type::Boolean.new.cast(nil)` returns `nil`, which is then written to `supplier_mappings.strip_*` and `imports.strip_*`, both declared `null: false`.
- The save raises `ActiveRecord::NotNullViolation`. `MappingApplier` rescues only `ActiveRecord::RecordInvalid`, so the error escapes and the request returns a 500.
- This blocks the main mapping flow, because most merchants leave both boxes unticked.
- Tests do not catch it: they call `MappingApplier` with `false` directly, and no controller test submits the form without the checkboxes.
- **Fix direction:** `params[:strip_leading_zeros] == "1"`, or add hidden `value="0"` inputs. Add a controller test that sends no checkbox params.
- **Verification [V-run]:** `MappingApplier` called with both flags cast from `nil` raised `ActiveRecord::NotNullViolation`.

## High

### R2-2. Retrying a failed apply always fails on a duplicate `batch_sequence`
- **File:** `app/services/inventory/apply_runner.rb:39-42`, `:92-125`
- `sequence = 0` restarts on every run. `sync_batches` has a unique index and validation on `[import_id, batch_sequence]`.
- On a retry, the first row that needs a **new** batch gets a sequence number that the earlier run already used. `create!` raises "Batch sequence has already been taken", `abort_apply!` puts the import back to `preview_ready`, and every later retry fails the same way.
- The remaining rows can never be written.
- **Fix direction:** Start from `@import.sync_batches.maximum(:batch_sequence).to_i`, or scope uniqueness to `sync_log_id`. Add a test that runs apply twice with a failure between the runs.
- **Verification [V-code].**

### R2-3. Concurrent previews for the same shop wipe each other's SKU index, so every row ends up unmatched
- **Files:** `app/services/imports/preview_builder.rb:36-54`, `app/services/skus/index_refresher.rb:48,84`
- `IndexRefresher` now takes and releases its own shop lock. `PreviewBuilder` takes the matching lock only afterwards, so another preview can run in between.
- In that gap, a second preview's refresh runs `shop_variant_skus.delete_all` and inserts rows under a new `sku_index_refresh_id`.
- The first import's `Matcher` then queries its own (now empty) refresh id and marks every row "No Shopify variant matches this SKU". The import is published as `preview_ready` with `eligible_count: 0`, and no error is raised.
- The code comment claims this cannot happen.
- **Fix direction:** Refresh and match inside a single critical section. Alternatively, keep index rows per refresh: delete only older refresh ids, and drop or rescope the shop-wide unique index on `variant_gid`.
- **Verification [V-code].**

### R2-4. An import can get stuck in `matching` or `mapped` with no way forward
- **Files:** `app/services/imports/preview_builder.rb:14-16`, `app/controllers/imports_controller.rb` (`preview` action), `app/views/imports/show.html.erb`
- The early `return failure(...)` guards (no location, incomplete columns, wrong state) do not move the import to `matching_failed`.
- **Scenario 1:** The mapping is saved, or reused, before a location is chosen. The automatic preview returns "Select an inventory location" and the import stays `mapped`. After the location is set, nothing re-queues the preview and the page has no "Build preview" button.
- **Scenario 2:** The `preview` action sets `matching` before the job runs. If the job then hits a guard, the "Building preview… reload shortly" banner stays up forever.
- **Fix direction:**
  - Route the guard failures through `fail_matching!`.
  - Check for a location in the controller before setting `matching`.
  - Show a "Build preview" button in the `mapped` state.
  - Re-queue previews for `mapped` imports once a location is saved.

### R2-5. After an uninstall and reinstall, background jobs call Shopify with an empty token and get 401s
- **File:** `app/models/shop.rb:37-54` (sets `shopify_token: ""` at line 47)
- This follows from keeping the shop on uninstall.
- `ShopifyApp::ShopSessionStorage.construct_session` builds a session with `access_token: ""`. That session is not `blank?`, so `TokenExchange#activate_shopify_session` (shopify_app 23.0.3, `token_exchange.rb:19`) never fetches a new token.
- Recovery happens only through `with_token_refetch` on a 401 **inside a controller request**. Jobs that use `with_shopify_session` (index refresh, eligibility, apply) have no such recovery.
- A merchant who reinstalls and uploads a CSV with a saved mapping gets an immediate `matching_failed` ("SKU index refresh failed"). This repeats until some foreground request happens to trigger the refetch.
- The `before_save` that clears `uninstalled_at` only runs once a new token is stored, so it does not help here.
- **Fix direction:** Override `self.retrieve_by_shopify_domain` (or `construct_session`) on `Shop` to return `nil` when `uninstalled?` or when `shopify_token` is blank. Add a reinstall test.
- **Verification [V-src].**

### R2-6. An import can stay in `applying` forever
- **Files:** `app/controllers/imports_controller.rb:117` (`claim_applying!`), `:126` (`cancel`), `app/jobs/inventory/apply_job.rb:9`, `app/models/shop.rb:37-54`
- If the worker is killed mid-run (OOM, deploy) or the job is lost, nothing times out the `applying` claim. `cancel`, `apply` and `preview` all refuse that state.
- `Shop#mark_uninstalled!` abandons the batches but leaves imports in `applying`.
- Neither `ApplyJob` nor `BuildPreviewJob` checks `shop.uninstalled?`.
- **Fix direction:**
  - In `mark_uninstalled!`, move `applying` imports to a terminal or recoverable state.
  - Add stale-`applying` recovery, for example a re-claim allowed after N minutes with no live job.
  - Return early from jobs when the shop is uninstalled.

## Medium

### R2-7. A failed apply returns the merchant to the Apply form with no explanation, and stores the raw exception text
- **Files:** `app/services/inventory/apply_runner.rb:55,252-256`, `app/views/imports/show.html.erb:25`
- `abort_apply!` is called with `merchant_safe_error(e)`, but it saves `persist_raw.presence || message`, which is the raw `e.message`.
- The view renders `error_message` only inside the `matching_failed` banner. After an abort, the import is `preview_ready`, so the page looks as if Apply was never clicked.
- **Fix direction:** Save the merchant-safe message and log the raw one. Show `error_message` in the `preview_ready` state as well, or add an `apply_failed` state.

### R2-8. A saved mapping cannot be changed, and the "Change" link always fails
- **Files:** `app/views/imports/show.html.erb:6`, `app/services/imports/mapping_applier.rb:17`
- Every path that saves a mapping now queues a preview right away, so the import leaves `mapped` within seconds.
- `MappingApplier` accepts only `awaiting_mapping` and `mapped`. The "Change" link on the reused-mapping banner therefore opens a form that always returns "Import is not ready for mapping."
- The "Change mapping" button for the `mapped` state was removed. The only way to fix a wrong mapping is to cancel and re-upload.
- **Fix direction:** Allow remapping from `preview_ready` and `matching_failed`: reset the import to `mapped` and re-queue the preview. Otherwise remove the link.

### R2-9. The normalization rules shown and recorded can differ from the rules used for matching
- **File:** `app/services/imports/preview_builder.rb:18,24-33,101`
- `sync_normalization_flags!` copies the mapping's flags onto the in-memory import, and the normalizer is built from them. The claim `update_all` (line 24) writes only the fingerprint, and `@import.reload` (line 33) throws the flags away.
- After a shared template is edited, a re-preview matches with the new rules. The preview page and `SyncLog.normalization_rules` still show the old ones, so the audit trail is wrong.
- **Fix direction:** Include `strip_leading_zeros` and `strip_dashes` in the claim `update_all`.

### R2-10. Blank lines in the CSV still become "invalid" rows
- **File:** `app/services/imports/row_stager.rb:58`
- `DialectDetector` now skips all-blank records, but `RowStager` still stages them.
- The file `"SKU;Qty\nA1;5\nB2;7\n\n\n"` (the new detector test case) produces 2 extra invalid rows with "SKU is blank." Those rows inflate `invalid_count` and appear in the exceptions report.
- **Fix direction:** Skip records whose cells are all blank in `parse_csv_rows`.

## Low

### R2-11. A permission error is retried 8 times instead of failing immediately
- **File:** `app/services/inventory/outcome_classifier.rb:32`
- The `:auth_refresh` check matches only the message text, `/ACCESS_DENIED|Unauthorized/i`. Shopify's message reads "Access denied for …" (a space, not an underscore), and the parsed `codes` list (`extensions.code == "ACCESS_DENIED"`) is never checked for it.
- A missing `write_inventory` scope therefore ends up `:unknown`, is retried 8 times, and is marked `needs_reconciliation` instead of failing with a clear reason.
- **Fix direction:** Add `codes.include?("ACCESS_DENIED")`.

## Owner decision required

### R2-12. Keeping shop data for analytics conflicts with the `shop/redact` webhook
- **File:** `app/jobs/shop_redact_job.rb:17-18` (still empty)
- Shopify sends `shop/redact` about 48 hours after uninstall. Apps must then erase that shop's data.
- The owner's requirement is to keep the shop for analytics. Once the redact job is implemented, it has to delete shop-identifying and merchant data: imports, rows, supplier mappings, sync logs and the SKU index.
- Analytics should keep only anonymised or aggregate figures, such as counts and dates, with no shop domain or SKUs.
- **The product owner needs to decide what to retain before Gate C.**

## Suggested fix order
1. R2-1 (checkbox 500), because it blocks the main flow.
2. R2-2 (retry-apply sequence collision), because a failed apply can never be finished.
3. R2-3 (concurrent preview wipes the index), because it gives wrong results silently.
4. R2-5 (reinstall token), because it breaks background jobs after a reinstall.
5. R2-4 and R2-6 (stuck states).
6. R2-7 through R2-11.

Each fix should come with a failing test written first. None of R2-1 to R2-11 is covered by the current suite.
