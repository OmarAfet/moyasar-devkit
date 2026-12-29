# 4. How secrets are handled

Date: 2026-12-30. Status: accepted.

## Context
Moyasar has no signature header. It sends the webhook's shared secret back in the body as
`secret_token`. The relay must check it, and the developer's app must be able to check it too.

## Decision
- Compare `secret_token` in constant time (`ActiveSupport::SecurityUtils.secure_compare`), as
  Moyasar's own plugins do.
- Store events without `secret_token`; add it back only in the forwarded body.
- Encrypt shared secrets and sandbox keys at rest (Active Record Encryption).
- Store CLI tokens as SHA-256 digests (the tokens have about 187 bits of entropy, so a fast hash
  is enough); show each token once.
- Production keys come from environment variables (`deploy/.env`), not a Rails master key;
  development and test use fixed public keys so a fresh clone works.

## Consequences
- A database dump alone reveals no usable secret.
- Losing the encryption keys makes stored secrets unreadable: back up `deploy/.env`.
