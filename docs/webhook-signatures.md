# Webhook Signature Verification

AnchorKit can sign outbound webhook deliveries and outbound HTTP requests with
an `X-Anchor-Signature` header. This page states exactly which bytes are
signed, how the header is written, which key requirements apply, and what each
verifier returns on failure.

**Sources:**

- [`src/webhook.rs`](../src/webhook.rs): webhook signing in
  `deliver_webhook_traced`, `verify_webhook_signature`,
  `verify_webhook_signature_with_replay_protection`, `NonceTracker`, and
  `MemoryNonceTracker`
- [`src/http_client.rs`](../src/http_client.rs): request signing in
  `OutboundRequestOptions::build_headers` and `verify_outbound_signature`, plus
  the `deliver_webhook_with_proxy` transport helpers

**Tests:** [`tests/webhook_middleware_tests.rs`](../tests/webhook_middleware_tests.rs)
and the unit tests in both source files (see [Related tests](#related-tests)).

Both modules are host-only: they are compiled out of `--features wasm` builds,
so signing and verification never run on-chain.

---

## Signing contract

| Property | Value |
| --- | --- |
| Algorithm | HMAC-SHA256 (HMAC with SHA-256), from the `hmac` and `sha2` crates |
| Signed input | The UTF-8 bytes of the body string, exactly as passed to the signer |
| Header name | `X-Anchor-Signature` |
| Header value | `sha256=` followed by the 32-byte digest as 64 lowercase hex characters |
| Encoding | Hex, not Base64 |

### Which bytes are signed

The signature covers the body string and nothing else:

- For webhooks, the `payload` argument of `deliver_webhook` (or
  `deliver_webhook_traced`). The `deliver_webhook_with_proxy` helpers send the
  same string as the POST body, with `Content-Type: application/json`.
- For outbound requests, the `body` argument of
  `OutboundRequestOptions::build_headers`.

There is no canonicalization. The signer does not parse JSON, sort keys,
normalize whitespace, trim, or add a trailing newline. The URL, the HTTP method,
and other headers (including the trace headers) are not signed. Any change to
the body, including reformatting the JSON, breaks the signature.

The header is sent only when a key is configured:
`WebhookDeliveryConfig::signing_key` for webhooks, or
`OutboundRequestOptions::with_signing_key` for requests. Without a key, the
request goes out unsigned.

A webhook signature is computed once per delivery. Every retry of that delivery
carries the same body and the same `X-Anchor-Signature` value. Delivery stops
retrying on any HTTP status below 400.

### Key requirements

- Both sides must hold the same key bytes. HMAC accepts a key of any length, and
  AnchorKit sets no minimum length. RFC 2104 discourages keys shorter than the
  digest size, so use at least 32 random bytes.
- `OutboundRequestOptions::with_signing_key` and
  `OutboundRequestOptions::validate` reject empty and ASCII-whitespace-only keys
  with the error `signing key cannot be empty or whitespace-only`.
- `WebhookDeliveryConfig::signing_key` is not validated. A webhook signed with
  an empty key can never pass `verify_webhook_signature`, which rejects empty
  keys.
- The header carries no key identifier. A receiver that accepts more than one
  key, for example during rotation, must try each key in turn.
- Keep the key out of logs and examples. `OutboundRequestOptions` hides the key
  in its `Debug` output. See [structured-logging.md](structured-logging.md) and
  [audit-log-sensitive-fields.md](audit-log-sensitive-fields.md).

---

## Verifying a signature

Pass the raw body as received, before any JSON parsing, and the
`X-Anchor-Signature` header value. Do not re-serialize a parsed body: the bytes
must be identical to what was signed.

Two verifiers exist. Both return `bool` and report only `true` or `false`: a
failure gives no reason. They differ in how strictly they read the header and
the key.

| Check | `verify_webhook_signature` ([`src/webhook.rs`](../src/webhook.rs)) | `verify_outbound_signature` ([`src/http_client.rs`](../src/http_client.rs)) |
| --- | --- | --- |
| Prefix | Exactly `sha256=` (case-sensitive) | `sha256=` in any ASCII case |
| Whitespace around the value | Rejected | Trimmed |
| Digest | Hex in either case; must decode to exactly 32 bytes | Exactly 64 hex characters in either case |
| Empty key | Rejected | Not checked |
| Body size | Bodies over `MAX_WEBHOOK_BODY_BYTES` (1,048,576 bytes, counted in bytes not characters) are rejected before any HMAC work | No limit |
| Comparison | `Mac::verify_slice` from the `hmac` crate (constant time) | XOR-fold over all 32 bytes (constant time) |

Use `verify_webhook_signature` to check webhooks sent by AnchorKit: it applies
the body size limit and rejects empty keys. If you call
`verify_outbound_signature`, reject empty keys yourself.

The outcomes below were checked against both verifiers with the synthetic
payload from the [worked example](#worked-example):

| Input | `verify_webhook_signature` | `verify_outbound_signature` |
| --- | --- | --- |
| Header and body exactly as sent | `true` | `true` |
| Digest in uppercase hex | `true` | `true` |
| Prefix written as `SHA256=` | `false` | `true` |
| Header value with surrounding spaces | `false` | `true` |
| Digest truncated to 62 hex characters | `false` | `false` |
| Bare hex digest without `sha256=` | `false` | `false` |
| Body re-serialized with extra spaces | `false` | `false` |
| Body with a trailing newline added | `false` | `false` |
| Empty key on both sides | `false` | `true` |
| Body over 1 MiB with a valid signature | `false` | `true` |

---

## Replay protection

A valid signature proves the body was not changed. It does not stop the same
signed body from being delivered again. To reject old or repeated deliveries,
use `verify_webhook_signature_with_replay_protection`:

```rust
pub fn verify_webhook_signature_with_replay_protection(
    payload: &str,
    signature_header: &str,
    key: &[u8],
    current_time: u64,
    max_age_seconds: u64,
    nonce_tracker: &mut impl NonceTracker,
) -> VerificationResult
```

The checks run in this order. The first failure is returned.

| Step | Check | Result on failure |
| --- | --- | --- |
| 1 | `verify_webhook_signature` passes | `InvalidSignature` |
| 2 | The body contains a readable `timestamp` and `nonce` (see below) | `InvalidTimestamp` |
| 3 | `timestamp` is not later than `current_time` | `InvalidTimestamp` |
| 4 | If `max_age_seconds > 0`: `current_time - timestamp` is less than `max_age_seconds` | `InvalidTimestamp` |
| 5 | The nonce is not empty after trimming | `InvalidSignature` |
| 6 | The tracker has not seen the nonce before | `ReplayDetected` |

If every check passes, the nonce is recorded and the result is `Valid`.

### Timestamp and nonce fields

The sender must put both fields in the signed body. AnchorKit does not add
them. The helper finds them by text search, not with a JSON parser:

- `"timestamp":` must be followed directly by an unsigned integer of Unix
  seconds. A space after the colon, or a quoted value, gives `InvalidTimestamp`.
- `"nonce":` must be followed by a quoted string. Whitespace before the opening
  quote is allowed. The value ends at the next `"`, so escaped quotes are not
  supported.
- The first occurrence of each field name in the body is used, even inside a
  nested object.

### Differences from the attestation window

The attestation rules in
[replay-protection-boundaries.md](replay-protection-boundaries.md) do not apply
here:

| Rule | Webhook helper | Attestation (`is_timestamp_valid`) |
| --- | --- | --- |
| Exactly `max_age` old | Rejected (the boundary is exclusive) | Accepted (the boundary is inclusive) |
| Timestamp in the future | Always rejected; no clock-skew allowance | Accepted up to `max_future_skew_secs` |
| Error type | `VerificationResult` | `ErrorCode::InvalidTimestamp` (5) |

### Nonce tracking

`MemoryNonceTracker` keeps nonces in process memory only:

- `MemoryNonceTracker::new()` has no capacity limit.
- `MemoryNonceTracker::with_capacity(n)` removes the nonce with the oldest
  timestamp when full. A capacity of `0` returns a `ValidationError`.
- `cleanup_expired(current_time, max_age_seconds)` drops nonces whose timestamp
  is older than `current_time - max_age_seconds`.

Receivers that run more than one process need a shared store. Implement the
`NonceTracker` trait for it.

Because retries reuse the same body, a retry of a delivery that the receiver
already accepted returns `ReplayDetected`. Deliveries stop retrying on any
status below 400.

### Configuration fields that are not enforced

`WebhookDeliveryConfig` has `max_payload_age_seconds` and
`require_nonce_for_replay_protection` fields, but no delivery or verification
code reads them. Setting them changes nothing. Freshness and nonce checks happen
only when the receiver calls `verify_webhook_signature_with_replay_protection`.

---

## Worked example

All values here are synthetic. Never use this key for a real endpoint.

| Item | Value |
| --- | --- |
| Key | `example-webhook-key` (19 ASCII bytes) |
| Body | `{"event":"transaction.updated","id":"mock-txn-001","timestamp":1700000000,"nonce":"nonce-0001"}` (95 bytes, no trailing newline) |
| Header | `X-Anchor-Signature: sha256=225d88cb2f5389bcf215b2a48f82cda4f225cebec44e47daa0521a7dec44a76b` |

Reproduce the digest with OpenSSL. `printf '%s'` avoids adding a newline:

```bash
printf '%s' '{"event":"transaction.updated","id":"mock-txn-001","timestamp":1700000000,"nonce":"nonce-0001"}' \
  | openssl dgst -sha256 -hmac 'example-webhook-key'
```

Verify it in Rust:

```rust
use anchorkit::webhook::{
    verify_webhook_signature, verify_webhook_signature_with_replay_protection,
    MemoryNonceTracker, VerificationResult,
};

let key = b"example-webhook-key";
let body = r#"{"event":"transaction.updated","id":"mock-txn-001","timestamp":1700000000,"nonce":"nonce-0001"}"#;
let header = "sha256=225d88cb2f5389bcf215b2a48f82cda4f225cebec44e47daa0521a7dec44a76b";

assert!(verify_webhook_signature(body, header, key));
// Reformatting the JSON changes the signed bytes.
assert!(!verify_webhook_signature(&body.replace(",", ", "), header, key));

let mut tracker = MemoryNonceTracker::new();
let now = 1_700_000_100; // 100 seconds after the payload timestamp
assert_eq!(
    verify_webhook_signature_with_replay_protection(body, header, key, now, 300, &mut tracker),
    VerificationResult::Valid
);
// The same delivery again is a replay.
assert_eq!(
    verify_webhook_signature_with_replay_protection(body, header, key, now, 300, &mut tracker),
    VerificationResult::ReplayDetected
);
```

---

## Related tests

| Behavior | Test |
| --- | --- |
| Signed delivery sends a header that verifies | `test_signed_payload_produces_header` |
| Unsigned delivery sends no header | `test_unsigned_config_produces_no_header` |
| Tampered body and wrong key fail | `test_verify_tampered_payload_fails`, `test_verify_wrong_key_fails` |
| Empty key fails | `test_verify_empty_secret_fails` |
| 1 MiB body limit | `test_verify_rejects_oversized_body_but_accepts_limit`, `verify_signature_rejects_oversized_body` |
| `max_age` boundary is exclusive; `0` means no limit | `timestamp_exactly_at_max_age_is_expired`, `max_age_seconds_zero_means_unlimited` |
| Empty and whitespace nonces fail | `empty_nonce_rejected_before_tracker_mutation`, `whitespace_nonce_rejected_before_tracker_mutation` |
| Outbound header trimming and prefix case | `verify_signature_trims_surrounding_whitespace`, `verify_signature_prefix_is_case_insensitive` |
| Outbound digest length and hex checks | `verify_signature_rejects_wrong_length_and_non_hex_digests` |
| Empty or whitespace signing keys rejected | `with_signing_key_rejects_empty_and_whitespace_keys` |
| Signing key hidden from `Debug` | `outbound_options_debug_redacts_signing_key_and_credentials` |

Related guides:

- [replay-protection-boundaries.md](replay-protection-boundaries.md): the
  attestation timestamp window
- [transport-http-retry-classification.md](transport-http-retry-classification.md#existing-webhook-behavior):
  how webhook delivery retries failures
- [proxy-and-credentials.md](proxy-and-credentials.md): proxy settings for the
  `deliver_webhook_with_proxy` helpers
- [structured-logging.md](structured-logging.md): why signature values are
  never logged
