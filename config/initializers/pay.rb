# Card payments through Stripe Checkout, via the Pay gem (see OnlinePayment). Keys come from ENV
# (STRIPE_PRIVATE_KEY, STRIPE_PUBLIC_KEY, STRIPE_SIGNING_SECRET) or credentials (stripe: private_key: ...);
# with no private key, Stripe payments are simply not offered. Stripe sends webhooks to /pay/webhooks/stripe.
Pay.setup do |config|
  config.business_name = ENV.fetch("APP_NAME", "Pack It In")
  config.enabled_processors = [ :stripe ]
  config.send_emails = false
end

# Records a completed Checkout session in the ledger. The family's return to the app does too (OnlinePaymentsController),
# whichever comes first; OnlinePayment#fulfill is idempotent. The lambda looks OnlinePayment up on each call, so
# code reloading in development is fine.
Pay::Webhooks.delegator.subscribe "stripe.checkout.session.completed", ->(event) { OnlinePayment.fulfill_from_webhook(event) }

# A payment that settles later (a bank debit) and then fails: the credit made on completion is reversed.
Pay::Webhooks.delegator.subscribe "stripe.checkout.session.async_payment_failed", ->(event) { OnlinePayment.reverse_from_webhook(event) }
