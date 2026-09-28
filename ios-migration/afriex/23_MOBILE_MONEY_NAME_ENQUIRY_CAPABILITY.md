# Afriex Mobile Money Name Enquiry Capability

Source: Afriex Business API support response received by SoftSolutions.

## Supported Name Enquiry

`GET /api/v1/payment-method/resolve` returns a recipient/account name only for:

- Nigeria (`NG`)
- Ghana (`GH`)

For these corridors, SoftSolutions compares the name entered by the user with the name returned by Afriex. A mismatch blocks saving or sending until the recipient details are corrected.

## Other Mobile Money Corridors

For corridors such as Kenya (`KE`), Afriex validates the mobile-money number and selected network but does not return `recipientName` or `accountName`.

SoftSolutions treats a successful route validation and destination activation as ready to receive. The app clearly tells the user that the route was validated but a provider name confirmation is unavailable; it never presents the user-entered name as provider-confirmed.

## Failure Handling

- A failed route validation blocks activation and shows the provider-safe error.
- A returned name that does not exactly match the entered name blocks activation.
- A successful route validation without a returned name is not an error and may proceed after Afriex creates the destination payment method.
