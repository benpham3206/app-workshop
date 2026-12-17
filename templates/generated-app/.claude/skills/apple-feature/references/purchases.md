# Purchases

- Save verified entitlement state before calling `Transaction.finish()`. Simulate a failed write, check that the transaction stays unfinished, then deliver it again after reopening and confirm it grants access once.
- Keep verified one-time access available offline. Treat subscription expiration and any offline grace period as explicit product rules. Test a long offline interval for a one-time purchase and test subscription expiry separately. Keep a user's existing data readable and exportable when a subscription expires.
- A transaction can arrive while a StoreKit refresh awaits a reply. Apply the reply together with verified updates received since the request started. Use transaction identity and ordering so a stale result cannot hide a new purchase or revive a revocation. Deliver an update mid-refresh and finish with an older reply in a test.
- Compare expiry to the later of the current and last trusted time so setting the clock back cannot reopen an expired local window. Persist the trusted time and test rollback after relaunch.
- Test rules with transaction values, a fake clock, and a failing store. In one project `SKTestSession.buyProduct` failed in the Mac host and `Product.purchase()` opened a window. Keep those calls out of unseen unit checks. Store presentation, restore, and real StoreKit delivery require their own authorized check.
