ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/fake_stripe_gateway"

# Tests run inside a transaction; tell double_entry so its own locking transaction is allowed to nest in it.
DoubleEntry::Locking.configuration.running_inside_transactional_fixtures = true

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Card payments are off unless a test turns them on (FakeStripeGateway::TestHelper),
    # whatever STRIPE_PRIVATE_KEY the developer's shell happens to have.
    setup do
      @env_stripe_key = ENV.delete("STRIPE_PRIVATE_KEY")
    end
    teardown do
      ENV["STRIPE_PRIVATE_KEY"] = @env_stripe_key
    end

    # Add more helper methods to be used by all tests here...

    # "family:12" / "fund:3" / "outside", as the transaction form submits accounts.
    def ledger_ref(account)
      return account if account.is_a?(String)

      account == :outside ? "outside" : "#{account.class.name.underscore}:#{account.id}"
    end

    # Records a ledger transaction directly, e.g. transact(from: :outside, to: families(:one), dollars: 50).
    def transact(from:, to:, dollars:, memo: nil, admin: nil)
      transaction = LedgerTransaction.new(from: ledger_ref(from), to: ledger_ref(to), amount: dollars.to_s, memo: memo, admin: admin)
      raise "couldn't record: #{transaction.errors.full_messages.to_sentence}" unless transaction.save

      transaction
    end

    # A saved Receipt with a photo attached, e.g. create_receipt(families(:one), dollars: "42.50").
    def create_receipt(family, dollars: "42.50", purpose: "Campout snacks", status: :pending)
      receipt = Receipt.new(family: family, amount_dollars: dollars, purpose: purpose, spent_on: Date.current, status: status)
      receipt.files.attach(io: file_fixture("receipt.png").open, filename: "receipt.png", content_type: "image/png")
      receipt.save!
      receipt
    end

    # Makes `event` a date of a (one-event) recurring series, which has no Event Account. Returns the event.
    def make_recurring(event)
      event.update_column(:event_series_id, EventSeries.create!(interval_weeks: 1, until_on: Date.new(2027, 7, 31)).id)
      event.reload
    end

    # The ProgramYear an event starting at `time` belongs in (created if needed), for building valid events.
    def program_year_for(time)
      ProgramYear.for(time || Time.current)
    end

    # The profile attributes every Family requires, for building or posting valid families.
    def profile_params(**overrides)
      { name: "The New Family", street_address: "1 Test Rd", city: "Springfield", state: "il", zip: "62701" }.merge(overrides)
    end
  end
end
