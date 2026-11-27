# Shopify offline token encryption assessment

**Status:** Assessment only. No storage migration was performed in Gate A fixes.  
**Date:** 2026-11-27  
**Columns:** `shops.shopify_token`, `shops.refresh_token`

## Current behaviour

- `Shop` includes `ShopifyApp::ShopSessionStorage` and stores the offline access token and refresh token as plain strings in PostgreSQL.
- `Shopify::RotateShopifyTokenJob` reads and writes these columns directly.
- This matches the default `shopify_app` session-storage pattern.

## Rails Active Record Encryption compatibility

Active Record Encryption (Rails 7+) can encrypt string attributes with:

```ruby
encrypts :shopify_token, :refresh_token
```

Compatibility notes:

1. **shopify_app session repository** loads `shopify_token` through Active Record attribute readers, so encryption is transparent for normal app code **after** keys are configured.
2. **Deterministic vs non-deterministic:** tokens should use non-deterministic encryption (default). Do not enable deterministic encryption unless a query-by-token requirement appears (it should not).
3. **Required keys:** `active_record_encryption.primary_key`, `deterministic_key`, and `key_derivation_salt` must exist in credentials/ENV before enabling. Missing keys break boot or decrypt.
4. **Existing plaintext rows:** enabling `encrypts` without a migration strategy will fail to decrypt current values on read. A support window / compress / migrate path is required.
5. **Background jobs and multiple processes:** every Solid Queue worker and web process needs the same encryption keys.
6. **Backups and replicas:** logical dumps will contain ciphertext only after migration; key loss equals permanent token loss and forces merchant re-auth.
7. **Partner / support debugging:** ciphertext prevents reading tokens from DB consoles without keys (desired), but complicates emergency recovery.

## Migration risks if encryption is introduced later

| Risk | Impact | Mitigation |
|---|---|---|
| Encrypt-in-place without dual-read | App cannot load sessions; all shops appear logged out | Dual-read plaintext+ciphertext, then encrypt, then plaintext-reject |
| Key rotation without previous keys | Cannot decrypt older ciphertext | Configure `previous` encryption keys during rotation |
| Partial deploy (web encrypted, workers not) | Intermittent token refresh failures | Deploy keys to all roles first; feature-flag encryption |
| Cloning staging from prod DB without keys | Staging cannot authenticate shops | Separate staging keys; never reuse prod tokens in staging |
| Searching/filtering on token columns | Impossible once encrypted | Do not query by token; shop lookup remains on `shopify_domain` |

## Recommendation

- **Do not encrypt in this Gate A fix set** (no product change requested beyond assessment).
- Before production hardening: prefer encrypting `shopify_token` and `refresh_token` with Active Record Encryption using a dual-read migration, after keys are provisioned in AWS Secrets Manager / Rails credentials for every runtime role.
- Keep `shopify_domain` and scope metadata unencrypted for operational queries.
- Re-test token exchange, offline session load, and `RotateShopifyTokenJob` on a development store after any encryption migration.
