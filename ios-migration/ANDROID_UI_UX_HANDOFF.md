# Android UI/UX Handoff From iOS

Date: 2026-04-21

This document captures the recent iOS UI/UX behavior that Android should mirror. Treat this as an implementation handoff, not a visual-only checklist: several UX changes depend on Firestore fields, Storage metadata, and callable functions.

## 1. Social Inbox

### Conversation Detail

- Use a realtime listener for `chats/{chatId}/messages`, ordered by `timestamp desc`, limited to the latest 150, then render ascending in the UI. Do not rely only on a manual refresh after sending.
- Keep the message composer docked at the bottom and keyboard-safe. The message list should fill the remaining height on small phones, tablets, and foldables.
- Message bubbles should stay readable on all widths. iOS caps bubble width at roughly 78 percent of the container with a max width around tablet size; Android should use a similar `widthIn(max = 460.dp)` and responsive horizontal padding.
- Show clear loading, empty, upload, and error states. The error alert should be high-signal and user-facing, not a raw Firebase exception where avoidable.
- Show delivery/read ticks for sent messages using `deliveredTo.{uid}` and `readBy.{uid}` maps.
- Mark incoming messages delivered/read when the conversation is open.

### Photo and Video Upload

- The `+` action should let the user choose photo or video.
- After selection, show a pending attachment preview/summary before send. The send button should indicate upload state and avoid duplicate sends while uploading.
- Images should be uploaded as JPEG. Videos should preserve a safe allowed MIME/extension where possible.
- Storage path must be `chat_attachments/{chatId}/{messageId}.{ext}`.
- Storage metadata must include `chatId`, `messageId`, and `uploaderUid`.
- Enforce client-side limits before upload: images under 8 MB, videos under 20 MB.
- After upload, write the Firestore message with `mediaUrl`, `mediaType`, and `mediaStoragePath`. The realtime listener should make the new media appear immediately.
- When validating a Firebase Storage download URL, accept both encoded and decoded path matching. A valid URL may contain `%2F` instead of `/`.

### Delete, Reply, and Share

- Long-press or overflow menu should expose `Reply`, `Share`, and sender-only delete.
- Delete labels should be media-aware: `Delete Photo`, `Delete Video`, or `Delete Message`.
- Media preview should also expose delete for the sender's own photo/video.
- Delete should be a soft delete in Firestore, then best-effort Storage deletion:
  - Set `isDeleted: true`, `deletedAt: serverTimestamp`, `deletedBy: currentUid`.
  - Clear `messageText`, `text`, `mediaUrl`, `mediaType`, and `mediaStoragePath`.
  - Attempt to delete the Storage object only if the sender owns it.
  - Render deleted messages as `Message deleted`.
- Reply writes should include `replyToMessageId`, `replyToText`, `replyToSenderId`, and `replyToSenderName`.
- Composer should show a reply preview with a cancel action before send.
- Share should be disabled for deleted messages. For media-only messages, share the media URL or open the native share sheet if Android supports it cleanly.

### Group Chat Consent and Exit

- Do not silently add people to a group without a consent path. Android should either require invitation acceptance or make the "added to group" state easy to exit immediately.
- Keep an explicit `Exit group` action. Once a user exits, prevent sending/uploading and hide them from active participant assumptions.
- Respect `exitedParticipantIds` when rendering member status and when allowing media upload.

### Audio/Video Call UX

- Incoming call notifications/popups must navigate to the actual call screen, not only show a toast/snackbar.
- Listen to `call_sessions` for the current `chatId`; keep `ringing` and `accepted` calls visible while fresh. iOS treats calls newer than 30 minutes as eligible so the caller screen does not disappear immediately after the receiver accepts.
- Store and read `callerId`, `receiverId`, `participantIds`, `callType`, `agoraChannelName`, `status`, `createdAt`, and `updatedAt`.
- The receiver tap path should open the call UI with the session id/channel and update status appropriately.

## 2. Wallet And Payments UX

### Payment Methods

- Do not describe card/bank setup as one combined "deposit plus payout" step.
- Cards are saved for Stripe funding/collection. They are not payout destinations in the customer remittance loop.
- US bank accounts can support Stripe ACH funding through Financial Connections when verified. Bank payout recipients are separate beneficiary records.
- Non-US bank accounts should be presented as bank payout recipients only when the backend supports that country/route.
- Mobile money funding methods require phone ownership OTP and provider verification before they can be used for Afriex mobile-money cash-in.
- Unsupported mobile money countries should be visible for discovery/search if desired, but saving and OTP should be disabled with clear copy.

### Funding / Collection Loop

- The current wallet model is transaction-only. Do not present customer stored-balance add-money/cash-out as a live production feature.
- For card-funded sends, Stripe collects from the saved card/debit card first; only after Stripe success should the backend queue the payout.
- For bank-funded sends, Stripe/ACH collection must be verified and backend-controlled before payout release.
- For mobile-money-funded sends, Afriex mobile-money cash-in is allowed only for sender countries in `AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES`.
- Do not route Stripe card/bank funding into Afriex mobile-money deposit APIs.
- External funding creation should go through callables such as `initiateTransfer` or `requestExternalDeposit`; Android should not create `deposit_requests` directly from the client.
- Use no-custody wording: "Funding status updates after confirmation." Do not say the customer's wallet balance increases.

### Send Money

- Send money supports recipient routes `MOBILE_MONEY` and `BANK_ACCOUNT` through the backend transfer path.
- Mobile-money payout countries and bank payout countries are separate allowlists; do not reuse one for the other.
- Current sandbox-enabled bank payout countries are Nigeria and Ghana only because the bank institution/payment-method endpoints reject other `countryCode` values.
- The step-two quote must be live/provider-aligned for the selected amount, source currency, destination currency, country, and route.
- The customer preview should show one total `Transfer fee`; provider fee and owner/top-up fee stay split only in backend/admin views.
- Android should validate that the quote still matches the current amount, source currency, target currency, country, and route at submit time.
- Beneficiary/mobile-money recipients should preserve the country, phone, network, and institution code captured during add-recipient.
- Bank recipients must allow alphanumeric account numbers or IBANs and must capture a supported bank/institution code when required.
- Receipt/activity UI should show one visible transfer lifecycle, not separate funding and payout rows.
- Receipt progress should be `Initiated -> In progress -> Delivered`; stop refresh/spinner animation once terminal.

### Agent Portal

- Agent cash-in, payout completion, and earnings cash-out should remain separate from normal user deposit/withdraw screens.
- Generated cash-out codes reserve funds immediately and release/refund if the code expires unused.
- Recent transactions should show human-readable labels/names where possible, not raw user ids.

## 3. Auth, Roles, And Permission UX

- Role routing should read `users/{uid}.role` and `users/{uid}.userRole`, with organizer/employer collection existence as fallback.
- Permission-denied screens should explain the missing role/access state and offer refresh/sign out where appropriate.
- Auth errors should distinguish temporary Firebase/App Check/network failures from bad credentials. Avoid a generic "internal error" when the underlying cause is recoverable or configuration-related.

## 4. Firebase Fields Android Should Support

### Chat Message Fields

- `senderId`
- `senderDisplayName`
- `messageText`
- `text`
- `timestamp`
- `isRead`
- `deliveredTo`
- `readBy`
- `mediaUrl`
- `mediaType`
- `mediaStoragePath`
- `replyToMessageId`
- `replyToText`
- `replyToSenderId`
- `replyToSenderName`
- `isDeleted`
- `deletedAt`
- `deletedBy`

### Storage

- Folder: `chat_attachments`
- Path shape: `chat_attachments/{chatId}/{messageId}.{ext}`
- Required metadata: `chatId`, `messageId`, `uploaderUid`

### Callable Functions Added To Recent UX

- `requestExternalDeposit`
- `requestMobileMoneyCashIn`
- `requestMobileMoneyCashOut`
- `listRecipientPayoutMethods`
- `getAfriexRates`
- `getAfriexInstitutions`
- `resolveAfriexAccount`
- `pollAfriexTransactionStatus`
- Existing wallet/payment callables still used: `getSecureExchangeRate`, `initiateTransfer`, `addPaymentMethod`, `attachExternalAccount`, `createUsBankAccountSetupIntent`, `addUsBankAccountFromFinancialConnections`, `requestMobileMoneyMethodVerification`, `requestMobileMoneyPhoneOtp`, `verifyMobileMoneyPhoneOtp`, `createConnectAccount`, `createConnectOnboardingLink`, and `getConnectAccountStatus`.

## 5. Android Acceptance Checklist

- Photo upload appears in the open chat without leaving/reopening the screen.
- Video upload appears in the open chat and opens a preview/player.
- Sender can delete own photo/video from the bubble menu and from preview.
- Receiver cannot delete another user's media.
- Reply preview appears in composer and the sent reply bubble shows the quoted message.
- Deleted messages remain in order as `Message deleted`.
- Incoming call notification tap opens the call screen and does not immediately drop.
- Chat detail fits small phones, large phones, tablets, and landscape without composer overlap.
- Card/bank funding stays on Stripe; mobile-money funding stays on Afriex where the source country is supported.
- Mobile-money or bank send cannot proceed until the live step-two conversion quote matches the current transfer.
- Payment Methods copy clearly separates deposits from payout/withdrawal setup.
