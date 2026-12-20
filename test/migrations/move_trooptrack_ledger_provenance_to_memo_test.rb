require "test_helper"
require Rails.root.join("db/migrate/20261219120000_move_trooptrack_ledger_provenance_to_memo")

class MoveTrooptrackLedgerProvenanceToMemoTest < ActiveSupport::TestCase
  Line = MoveTrooptrackLedgerProvenanceToMemo::Line

  def line(metadata)
    Line.create!(account: "fund", scope: "1", partner_account: "external", amount: 100, balance: 100, code: "deposit",
                 effective_date: Date.current, metadata: metadata)
  end

  def migrate
    ActiveRecord::Migration.suppress_messages { MoveTrooptrackLedgerProvenanceToMemo.new.up }
  end

  test "moves the TroopTrack source and deposit tender type into the memo" do
    imported = line("memo" => "Popcorn sales", "tender_type" => "Check", "source" => "trooptrack", "reconciled" => true)
    deposit = line("memo" => "", "tender_type" => "TroopTrack Deposit", "source" => "trooptrack")
    other = line("memo" => "Dues", "tender_type" => "Cash", "admin_id" => 1)

    migrate

    assert_equal({ "memo" => "Popcorn sales; Imported from TroopTrack", "tender_type" => "Check", "reconciled" => true }, imported.reload.metadata)
    assert_equal({ "memo" => "Imported from TroopTrack (TroopTrack deposit)" }, deposit.reload.metadata)
    assert_equal({ "memo" => "Dues", "tender_type" => "Cash", "admin_id" => 1 }, other.reload.metadata, "other lines are untouched")
  end

  test "keeps the memo within LedgerEntry's 200-character limit" do
    long = line("memo" => "x" * 200, "source" => "trooptrack")

    migrate

    memo = long.reload.metadata["memo"]
    assert_equal 200, memo.length
    assert memo.end_with?("; Imported from TroopTrack")
  end
end
