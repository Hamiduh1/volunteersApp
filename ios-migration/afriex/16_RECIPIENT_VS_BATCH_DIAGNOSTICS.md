# Individual Recipients And Payment Batches

The Afriex Add Recipient and Update Recipient examples supplied for this
review are payment-batch operations. They require an existing batch, include an
amount, and require the `PAYMENT_BATCH.UPDATE` permission. An update using a
`paymentMethodId` can modify a saved provider account. Do not use these APIs
to implement an individual Send Money recipient without a separately approved
batch product design and a review of the account and payment consequences.

The individual recipient flow remains Android/iOS callable -> Cloud Functions
-> Afriex payment-method resolution -> server-saved recipient in
`users/{uid}/beneficiaries`. Pending recipients remain blocked from sending.
A payment method and transaction are created by
the existing payout flow when needed. Mobile-money route availability and
provider permissions must still be enabled for the production account.

Afriex documents a 400 response when account-name lookup is unavailable for a
country and asks the customer to provide the name. That response alone is not
proof of account ownership. The current customer-confirmed policy must not be
confused with a provider-confirmed name or a successful payout. A genuine
provider outage remains pending and is not sendable. Confirm destination
details directly with the recipient.

Afriex documents an `x-request-id` response header for support. Failed
payment-method resolution logs may include the sanitized opaque ID, HTTP
status, country and institution code. Do not send API keys, unmasked phone
numbers, or full request/response bodies to logs or support. A request ID is
available only if the provider supplied a valid header. Logging it does not
resolve a provider-side 500 or establish its cause.

References:

- https://docs.afriex.com/llms.txt
- https://docs.afriex.com/api-reference/endpoint/payment-methods/resolve
- https://docs.afriex.com/api-reference/endpoint/payment-methods/create
- https://docs.afriex.com/api-reference/endpoint/payment-batches/add-recipient

No sandbox behavior, real-money transactions, credentials, batch operations,
or iOS client behavior are changed by this diagnostic update.
