# 6. STC Pay to trigger test events

Date: 2026-12-30. Status: accepted.

## Context
`mdk trigger` must make Moyasar send a real event without a browser. Card payments in the
sandbox return a 3-D Secure `transaction_url`, which needs a browser step. Moyasar's STC Pay
sandbox completes by API: a test mobile number starts the payment and the OTP decides the result.

## Decision
Use STC Pay: OTP 123456 for `payment_paid`, 111111 for `payment_failed`, and a refund of a paid
payment for `payment_refunded`. Amount 1.00 SAR. Values from docs.moyasar.com (checked 2026-12-30).

## Consequences
- Works with no browser; checked against the real sandbox on 2026-12-30.
- Events tied to cards (authorized, captured, voided) are not triggered yet.
