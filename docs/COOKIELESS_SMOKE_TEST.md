# Cookieless / Incognito embedded-app smoke test (Gate A / F1)

**Requirement:** PRODUCT_SPEC.md §2 and F1 - app must work without third-party cookies or localStorage (Chrome Incognito). Uploads authenticate with App Bridge ID token (`Authorization: Bearer …`).

## What was implemented for this flow

- `ShopifyApp.configure` sets `new_embedded_auth_strategy = true` and `embedded_app = true`.
- Controllers use `ShopifyApp::EnsureHasSession` (token exchange + cookieless-safe CSRF skip when a valid session JWT is present).
- CSV upload form uses Stimulus `authenticated-upload` to POST multipart data with `Authorization: Bearer <idToken>` from `shopify.idToken()`.
- Header confirmation, dialect override, mapping, apply, cancel, preview retry, and location settings forms use Stimulus `authenticated-form` with the same Bearer pattern.
- Classic cookie-only multipart submit is no longer the primary upload path.

## Manual smoke procedure

1. Start the app with Shopify CLI tunnelling (not cookie-dependent localhost-only Admin embed):
   - `shopify app dev` (use the CLI tunnel URL Shopify provides; avoid relying on third-party cookies).
2. Open Chrome **Incognito** (third-party cookies blocked by default).
3. Install / open the app from the development store Admin (Apps → Stock Mapper).
4. Confirm the dashboard empty state loads inside the Admin iframe without a login loop.
5. Navigate to **Upload CSV**.
6. Upload a small UTF-8 CSV (`SKU,Quantity` + one data row).
7. Confirm redirect to dialect / mapping UI and that the file is stored on the import.
8. Optionally override delimiter/encoding and confirm re-parse.
9. Confirm browser DevTools → Network shows the upload request includes `Authorization: Bearer …` and succeeds without depending on a third-party cookie to Shopify.

## Execution record

| Field | Value |
|-------|-------|
| Date attempted | 2026-11-27 |
| Environment | Local repo + Shopify CLI / Partner app `Stock Mapper` |
| Browser | Chrome Incognito (planned) |
| Result | **Updated 2026-11-27:** Incognito skipped (Shopify login limitation). Normal Chrome session opened via Shopify CLI preview URL against running `shopify app dev --use-localhost` for `forge-app.myshopify.com`. App shell loaded (`forge-app · Stock Mapper · Shopify`). Agent could not click through UI without Chrome “Allow JavaScript from Apple Events” or Cursor Computer Use Accessibility/Screen Recording. Live Gate B preview/apply/conflict were verified against the same store through the local app backend + offline Admin GraphQL. |
| Code readiness | Upload/mapping forms send Bearer tokens via App Bridge `idToken()` when opened inside Admin. |
| Follow-up required | Optional UI click-through after enabling Chrome Apple Event JS or Computer Use permissions. |

## Automated coverage adjacent to this smoke

- `test/controllers/imports_controller_test.rb` - unauthenticated upload redirects; authenticated create/show/confirm are shop-scoped.
- Does **not** replace the live Incognito Admin iframe test.
