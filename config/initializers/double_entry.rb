require "double_entry"

# Family and pack money lives in a double-entry ledger (the double_entry gem). Every transfer writes two
# lines, so "outside the pack" is an account too: a deposit is a transfer from :external to an account
# and a withdrawal is a transfer from an account to :external. Balances may go negative (no
# positive_only), and all accounts, :external included, always sum to zero.
Money.default_currency = "USD"
Money.locale_backend = :i18n

DoubleEntry.configure do |config|
  config.json_metadata = true

  config.define_accounts do |accounts|
    # Compared by class name rather than constant so this initializer never holds a reloadable class.
    scoped_to = lambda do |model|
      lambda do |record|
        raise "not a #{model}" unless record.class.name == model
        record.id
      end
    end

    accounts.define(identifier: :family, scope_identifier: scoped_to.call("Family"))
    accounts.define(identifier: :fund, scope_identifier: scoped_to.call("Fund"))
    accounts.define(identifier: :event, scope_identifier: scoped_to.call("Event"))
    accounts.define(identifier: :external)
  end

  config.define_transfers do |transfers|
    %i[family fund event].each do |account|
      transfers.define(from: :external, to: account, code: :deposit)
      transfers.define(from: account, to: :external, code: :withdrawal)

      %i[family fund event].each { |other| transfers.define(from: account, to: other, code: :transfer) }
    end

    # A family paying for what its RSVPs cost (EventPayment); its own code so statements can say "Payment".
    transfers.define(from: :family, to: :event, code: :payment)
    # Card money crediting a Scout Account from the Online Payments fund (OnlinePayment).
    transfers.define(from: :fund, to: :family, code: :online_payment)
    # Paying a family back for an accepted Receipt, into its Scout Account.
    transfers.define(from: :fund, to: :family, code: :reimbursement)
    transfers.define(from: :event, to: :family, code: :reimbursement)
  end
end

# The day a line counts on (LedgerEntry#effective_date). Backdating sets it rather than rewriting created_at, since
# the gem's running balances follow insertion order; every other line counts on the day it's recorded.
# (The gem loads its Line model after initialization.)
Rails.application.config.after_initialize do
  DoubleEntry::Line.before_create { self.effective_date ||= Time.zone.today }
end
