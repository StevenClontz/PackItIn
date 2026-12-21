require "test_helper"

class LedgerEntryTest < ActiveSupport::TestCase
  def record(from:, to:, dollars:, **details)
    transaction = LedgerTransaction.new(from: ledger_ref(from), to: ledger_ref(to), amount: dollars.to_s, admin: families(:admin), **details)
    assert transaction.save, transaction.errors.full_messages.to_sentence
    transaction.entry
  end

  test "is found by either of its lines and names both accounts" do
    entry = record(from: :outside, to: funds(:general), dollars: 40, memo: "Popcorn", payee: "Council", check_number: "1001",
                   tender_type: "Check", reconciled: "1")

    [ entry.credit.id, entry.debit.id ].each do |id|
      found = LedgerEntry.find(id)
      assert_equal entry.id, found.id
      assert_equal :outside, found.from_owner
      assert_equal funds(:general), found.to_owner
      assert_equal Money.new(40_00), found.money
      assert_equal [ "Popcorn", "Council", "1001", "Check" ], [ found.memo, found.payee, found.check_number, found.tender_type ]
      assert found.reconciled?
      assert_equal families(:admin), found.recorded_by
    end
  end

  test "editing details and date changes both lines but not the balances" do
    entry = record(from: :outside, to: families(:one), dollars: 25)

    assert entry.update(date: "2026-01-15", amount: "25.00", memo: "Dues", payee: "Sam", check_number: "", tender_type: "Cash", reconciled: "1")

    reloaded = LedgerEntry.find(entry.id)
    assert_equal Date.new(2026, 1, 15), reloaded.effective_date
    assert_equal Date.new(2026, 1, 15), reloaded.debit.effective_date
    assert_equal Time.zone.today, reloaded.recorded_at.to_date, "created_at stays the insertion time"
    assert_equal [ "Dues", "Sam", "Cash" ], [ reloaded.memo, reloaded.payee, reloaded.tender_type ]
    assert_nil reloaded.check_number
    assert_equal reloaded.credit.metadata, reloaded.debit.metadata
    assert_equal families(:admin).id, reloaded.metadata["admin_id"], "other metadata is kept"
    assert_equal Money.new(25_00), families(:one).balance
  end

  test "changing the amount voids the original and records the new amount" do
    entry = record(from: :outside, to: funds(:general), dollars: 30, memo: "Donation")

    assert entry.update(date: entry.date.to_s, amount: "35", memo: "Donation (corrected)")

    assert LedgerEntry.find(entry.id).voided?
    replacement = entry.replacement
    assert_equal Money.new(35_00), replacement.money
    assert_equal "Donation (corrected)", replacement.memo
    assert_equal funds(:general), replacement.to_owner
    assert_equal Money.new(35_00), funds(:general).balance
  end

  test "voiding records a reversing transfer and can't be repeated" do
    entry = record(from: families(:one), to: funds(:general), dollars: 12, memo: "T-shirt")
    assert_equal Money.new(-12_00), families(:one).balance

    assert entry.void(admin: families(:admin))
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(0), funds(:general).balance

    voided = LedgerEntry.find(entry.id)
    assert voided.voided?
    reversal = LedgerEntry.find(voided.voided_by_id)
    assert_equal entry.id, reversal.voids_id
    assert_equal "Void: T-shirt", reversal.memo
    assert_equal funds(:general), reversal.from_owner

    assert_not voided.void(admin: families(:admin))
    assert_includes voided.errors.full_messages, "This transaction is already voided"
    assert_not reversal.void(admin: families(:admin))
    assert_not voided.update(date: voided.date.to_s, amount: voided.amount, memo: "changed")
  end

  test "voids reverse deposits as withdrawals" do
    entry = record(from: :outside, to: funds(:general), dollars: 10)
    entry.void(admin: families(:admin))

    assert_equal :withdrawal, LedgerEntry.find(LedgerEntry.find(entry.id).voided_by_id).code
    assert_equal Money.new(0), Ledger.total_held
  end

  test "a transaction touching an archived fund can't be voided or change amount" do
    entry = record(from: :outside, to: funds(:campout), dollars: 5)
    record(from: funds(:campout), to: :outside, dollars: 5)
    funds(:campout).archive

    assert_not entry.void(admin: families(:admin))
    assert_includes entry.errors.full_messages, "Campout Fund (#{funds(:campout).program_year.name}) is archived: unarchive the fund first"
    assert_not entry.update(date: entry.date.to_s, amount: "6")
    assert entry.update(date: entry.date.to_s, amount: "5", memo: "details are still editable")
  end

  test "rejects a bad amount or date" do
    entry = record(from: :outside, to: funds(:general), dollars: 5)

    assert_not entry.update(date: "not a date", amount: "0")
    assert_includes entry.errors[:date], "must be a date"
    assert_includes entry.errors[:amount], "must be greater than zero"
  end

  test "credit_lines lists one line per transaction, optionally for one account" do
    record(from: :outside, to: funds(:general), dollars: 5)
    record(from: funds(:general), to: families(:one), dollars: 2)
    record(from: :outside, to: families(:two), dollars: 1)

    assert_equal 3, LedgerEntry.credit_lines.count
    assert_equal 2, LedgerEntry.credit_lines(account: funds(:general).ledger_account).count
    assert_equal 1, LedgerEntry.credit_lines(account: LedgerEntry.account_for(ledger_ref(families(:two)))).count
  end

  test "only money in or out of the pack is reconciled" do
    deposit = record(from: :outside, to: funds(:general), dollars: 10, reconciled: "1")
    transfer = record(from: funds(:general), to: families(:one), dollars: 5, reconciled: "1")

    assert deposit.reconcilable?
    assert LedgerEntry.find(deposit.id).reconciled?
    assert_not transfer.reconcilable?
    assert_nil LedgerEntry.find(transfer.id).metadata["reconciled"]

    assert transfer.update(date: transfer.date.to_s, amount: transfer.amount, reconciled: "1")
    assert_nil LedgerEntry.find(transfer.id).metadata["reconciled"]
  end

  test "filters credit lines by reconciliation and lists what's left to reconcile" do
    reconciled = record(from: :outside, to: funds(:general), dollars: 10, reconciled: "1")
    open = record(from: funds(:general), to: :outside, dollars: 3)
    voided = record(from: :outside, to: families(:one), dollars: 4)
    voided.void(admin: families(:admin))
    record(from: funds(:general), to: families(:one), dollars: 2)

    ids = ->(lines) { lines.pluck(:id).sort }
    assert_equal [ reconciled.id ], ids.call(LedgerEntry.reconciled_lines(LedgerEntry.credit_lines, true))
    assert_includes ids.call(LedgerEntry.reconciled_lines(LedgerEntry.credit_lines, false)), voided.id
    assert_equal [ open.id ], ids.call(LedgerEntry.to_reconcile(LedgerEntry.credit_lines))
  end

  test "marks entries reconciled in bulk, skipping ones that can't be" do
    first = record(from: :outside, to: funds(:general), dollars: 10, memo: "Dues")
    second = record(from: funds(:general), to: :outside, dollars: 3)
    by_debit = record(from: :outside, to: funds(:general), dollars: 6)
    transfer = record(from: funds(:general), to: families(:one), dollars: 2)
    voided = record(from: :outside, to: families(:one), dollars: 4)
    voided.void(admin: families(:admin))

    assert_equal 2, LedgerEntry.mark_reconciled([ first.id, second.id, by_debit.debit.id, transfer.id, voided.id ].map(&:to_s))

    assert LedgerEntry.find(first.id).reconciled?
    assert_equal true, LedgerEntry.find(first.id).debit.metadata["reconciled"]
    assert_equal "Dues", LedgerEntry.find(first.id).memo
    assert LedgerEntry.find(second.id).reconciled?
    assert_not LedgerEntry.find(by_debit.id).reconciled?, "only credit line ids count"
    assert_nil LedgerEntry.find(transfer.id).metadata["reconciled"]
    assert_not LedgerEntry.find(voided.id).reconciled?
  end

  test "exports entries as CSV" do
    record(from: :outside, to: funds(:general), dollars: 10, memo: "Dues, fall", reconciled: "1")
    record(from: funds(:general), to: families(:one), dollars: 2)

    rows = CSV.parse(LedgerEntry.to_csv(LedgerEntry.load(LedgerEntry.credit_lines.order(:id))))
    assert_equal LedgerEntry::CSV_HEADERS, rows.first
    assert_equal [ "Outside the pack", "Fund: General", "10.00", "Dues, fall", "Yes" ], rows[1].values_at(1, 2, 3, 4, 8)
    assert_equal [ "Fund: General", "Scout Account: #{families(:one).name}", "2.00", nil ], rows[2].values_at(1, 2, 3, 8)
  end

  test "the CSV export escapes text a spreadsheet would run as a formula" do
    [ "=1+1", "+1", "-1", "@SUM(A1)", "\t=1", "\r=1", "\n=1" ].each do |text|
      assert_equal "'#{text}", LedgerEntry::CSV_ESCAPE_FORMULAS.call(text)
    end
    [ "Dues = $5", "a-b", "", nil, 12 ].each do |value|
      value.nil? ? assert_nil(LedgerEntry::CSV_ESCAPE_FORMULAS.call(value)) : assert_equal(value, LedgerEntry::CSV_ESCAPE_FORMULAS.call(value))
    end

    entry = record(from: :outside, to: funds(:general), dollars: 10, memo: "=1+1", payee: "@SUM(A1)", check_number: "-5")
    row = CSV.parse(LedgerEntry.to_csv([ entry ])).last
    assert_equal [ "10.00", "'=1+1", "'@SUM(A1)", "'-5" ], row.values_at(3, 4, 5, 6)
  end

  test "record returns its own transfer even if another one is written right after it" do
    # Simulate a concurrent writer (another database than SQLite won't serialise them) inserting lines
    # between the transfer and the lookup.
    original = DoubleEntry.method(:transfer)
    interleaved = false
    DoubleEntry.singleton_class.alias_method(:transfer_without_interleaving, :transfer)
    DoubleEntry.define_singleton_method(:transfer) do |*args, **kwargs|
      lines = original.call(*args, **kwargs)
      unless interleaved
        interleaved = true
        now = Time.current
        row = { account: "fund", scope: "1", partner_account: "family", partner_scope: "2", code: "transfer", balance: 0, effective_date: now.to_date,
                created_at: now, updated_at: now }
        DoubleEntry::Line.insert_all!([ row.merge(amount: -777), row.merge(amount: 777) ])
      end
      lines
    end
    begin
      entry = record(from: :outside, to: families(:one), dollars: 25, memo: "Mine")
    ensure
      DoubleEntry.singleton_class.alias_method(:transfer, :transfer_without_interleaving)
      DoubleEntry.singleton_class.remove_method(:transfer_without_interleaving)
    end

    assert interleaved
    assert_equal Money.new(25_00), entry.money
    assert_equal families(:one), entry.to_owner
    assert_equal "Mine", LedgerEntry.find(entry.id).memo
  end

  test "backdating sets effective_date and leaves created_at and running balances in insertion order" do
    record(from: :outside, to: families(:one), dollars: 10)
    backdated = record(from: :outside, to: families(:one), dollars: 5, date: 1.month.ago.to_date.iso8601)

    assert_equal 1.month.ago.to_date, backdated.effective_date
    assert_equal 1.month.ago.to_date, backdated.debit.reload.effective_date
    assert_in_delta Time.current, backdated.debit.created_at, 1.minute
    assert_equal Money.new(15_00), backdated.debit.balance, "the running balance follows insertion order"

    assert backdated.update(date: 2.months.ago.to_date.iso8601, amount: "5.00")
    assert_equal 2.months.ago.to_date, backdated.debit.reload.effective_date
    assert_in_delta Time.current, backdated.debit.created_at, 1.minute
  end

  test "an amount change keeps the entry's effective date" do
    entry = record(from: :outside, to: families(:one), dollars: 10, date: "2026-03-02")
    assert entry.update(date: "2026-03-02", amount: "12.00")
    assert_equal Date.new(2026, 3, 2), entry.replacement.effective_date
  end

  test "lines recorded without LedgerEntry count on the day they're written" do
    DoubleEntry.lock_accounts(Ledger.external, families(:one).ledger_account) do
      DoubleEntry.transfer(Money.new(1_00), from: Ledger.external, to: families(:one).ledger_account, code: :deposit)
    end
    assert_equal Time.zone.today, families(:one).ledger_lines.first.effective_date
  end
end
