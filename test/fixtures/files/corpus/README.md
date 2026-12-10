# Gate B synthetic corpus fixtures (PRODUCT_SPEC §12)

Applicable automated cases for Gate B: **1–28 and 31–34**.

| Case | Status |
|---|---|
| 27 | **N/A** — mutation batch size is 1; mixed multi-row batch semantics are not exercised |
| 29 | Covered by `Imports::ExpiredCsvPurger` / `Imports::PurgeExpiredCsvJob` (+ sync-log purge) |
| 30 | **Gate C deferred** — full webhook registration hard-suite beyond uninstall/redact jobs |

Expected outcomes are asserted in `test/corpus/gate_b_corpus_test.rb` and related unit tests.
