# Android handoff: sponsored ads and garage sales

The current Functions and Firestore rules changes in this workspace are local. Carry them into the active Android deployment workspace and deploy compatible Functions and rules together.

- Post ads with `postSponsoredAd`. For Stripe, send `paymentRail: STRIPE` and open the returned `checkoutUrl`; do not mark the ad live until Stripe confirmation. For mobile money, first obtain an eligible verified method from `getPlatformFeeMobileMoneyOptions`, then send `paymentRail: MOBILE_MONEY` and `paymentMethodId`. Show pending until the provider confirms publication.
- Check that the active Android client sends these fields, honors the server's eight-media limit, uses owned `ads/{uid}/...` uploads, and submits HTTPS links. Found-document posts must not publish media or a phone number.
- Garage sales use `requestGarageSalePurchase` and Stripe Connect. Show the seller breakdown as an estimate before Stripe fees. Existing checkout links are revalidated when requested again, but a link already issued can still be opened independently; closing a sale does not itself revoke the Stripe session.
- A garage checkout is keyed by sale, buyer and entered amount. A completed order at the same amount is currently reused as completed, so a second purchase for that amount needs a separately designed purchase identity. Changing an amount can create another checkout; test duplicate-payment handling carefully.
- The ad checkout draft identity includes uploaded media URLs. If a response is lost and a retry reuploads media, the new URLs can create a different order. A durable draft identity and cross-rail recovery need implementation before claiming retries are safe.

Test Stripe success, cancel and delayed confirmation; eligible and unavailable mobile money; retry after a lost response; concurrent free posts; and an ended/deleted garage listing with a previously issued link. Do not test with real customer charges without a controlled test plan.
