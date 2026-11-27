# Amazon S3 configuration (Gate A)

Production Active Storage uses the `amazon` service (`config/storage.yml`).

## Configured in the application

| Item | Where | Status |
|------|-------|--------|
| Active Storage service `:amazon` in production | `config/environments/production.rb` | Configured |
| Disk service in development | `config/environments/development.rb` | Configured |
| `:test` service in test | `config/environments/test.rb` | Configured |
| Bucket / region / credentials from ENV | `config/storage.yml`, `.env.example` | Configured (values must be supplied) |
| Default region fallback `us-east-1` | `config/storage.yml` | Configured |
| Authenticated upload path | `ImportsController#create` behind `EnsureHasSession` | Configured |
| Merchant file download UI / signed report URLs | Gate B/C | **Not implemented** (no product download in Gate A) |

## Required environment variables

| Variable | Purpose | Example |
|----------|---------|---------|
| `AWS_ACCESS_KEY_ID` | IAM access key | `AKIA...` |
| `AWS_SECRET_ACCESS_KEY` | IAM secret | (secret) |
| `AWS_REGION` | Bucket region | `us-east-1` |
| `AWS_S3_BUCKET` | Bucket name | `stock-mapper-production` |

Credentials may alternatively be stored under Rails credentials:

```yaml
aws:
  access_key_id: ...
  secret_access_key: ...
```

## Requires AWS provisioning (not done by the app)

These controls are **ops responsibilities**. The Rails app does not create or enforce them.

### 1. Encryption at rest

- Enable **SSE-S3** (AES-256) or **SSE-KMS** as the bucket default encryption.
- `config/storage.yml` does not currently pass `upload: { server_side_encryption: ... }`. Bucket-default encryption is sufficient if set in AWS; optionally add explicit SSE headers later for defense in depth.

### 2. Block public access

- Turn **Block all public access** ON for the bucket.
- Do not attach a public-read bucket policy.
- Active Storage should use private objects only.

### 3. IAM permissions (minimum)

On the app bucket:

- `s3:PutObject`
- `s3:GetObject`
- `s3:DeleteObject`
- `s3:ListBucket` (prefix-scoped if possible)

Prefer an IAM role on the compute host over long-lived access keys when the hosting environment allows it.

### 4. Network / TLS

- Require HTTPS for all S3 API access (AWS default for SDK).
- Restrict bucket policy with `aws:SecureTransport` if desired.

### 5. Authenticated downloads

- Gate A has no merchant download UI for uploaded CSVs.
- When Gate B/C adds reports/downloads: use token-authenticated `fetch` + blob (or short-lived Active Storage signed URLs minted after `EnsureHasSession`). Never expose permanent public object URLs.
- Confirm Active Storage routes are not left world-readable without auth wrapping.

### 6. Retention

- Uninstall destroys shop/imports (Active Record `dependent: :destroy`); blob purge follows Active Storage defaults when records are destroyed.
- Automatic 30-day CSV purge is **not** implemented in Gate A.

## Verification checklist (ops)

- [ ] Bucket exists in `us-east-1` (or the chosen region matches `AWS_REGION`)
- [ ] Default encryption enabled
- [ ] Block Public Access enabled
- [ ] IAM user/role permissions verified with a test `PutObject` / `GetObject` / `DeleteObject`
- [ ] Production ENV/credentials set on web and worker processes
- [ ] Smoke: upload a CSV in a staging environment and confirm the object is private in S3

## Notes

- This app does **not** provision AWS resources.
- Hosting target: AWS `us-east-1` unless product owner changes region.
