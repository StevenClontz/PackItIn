# Stands in for OnlinePayment::StripeGateway so tests never call Stripe. Sessions it creates are remembered so a
# test can then "pay" one (FakeStripeGateway.paid_session) and send it back through the webhook or return page.
module FakeStripeGateway
  Session = Struct.new(:id, :url, :status, :payment_status, :amount_total, :payment_intent, :metadata, keyword_init: true)

  class << self
    attr_accessor :created

    def reset
      self.created = []
    end

    def create_session(family, email: nil, **options)
      created << options.merge(family: family, email: email)
      Session.new(id: "cs_test_#{created.size}", url: "https://checkout.stripe.test/#{created.size}")
    end

    def retrieve_session(session_id)
      @retrievable.fetch(session_id)
    end

    # What Stripe reports once the family has completed Checkout and paid for `online_payment`.
    def paid_session(online_payment, **overrides)
      Session.new(id: online_payment.stripe_checkout_session_id, status: "complete", payment_status: "paid", amount_total: online_payment.charge.cents,
                  payment_intent: "pi_test_#{online_payment.id}", metadata: { "online_payment_id" => online_payment.id.to_s }, **overrides)
    end

    def will_retrieve(session)
      (@retrievable ||= {})[session.id] = session
    end
  end

  # Include in a test class: card payments are enabled and go to this fake.
  module TestHelper
    def self.included(base)
      base.setup do
        @previous_stripe_key = ENV["STRIPE_PRIVATE_KEY"]
        ENV["STRIPE_PRIVATE_KEY"] = "sk_test_fake"
        OnlinePayment.gateway = "FakeStripeGateway"
        FakeStripeGateway.reset
      end
      base.teardown do
        ENV["STRIPE_PRIVATE_KEY"] = @previous_stripe_key
        OnlinePayment.gateway = "OnlinePayment::StripeGateway"
      end
    end
  end
end
