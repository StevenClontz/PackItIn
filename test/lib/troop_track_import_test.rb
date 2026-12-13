require "test_helper"

class TroopTrackImportTest < ActiveSupport::TestCase
  DIR = Rails.root.join("test/fixtures/files/trooptrack")

  def import(dir: DIR, dry_run: false)
    TroopTrackImport.new(dir: dir, dry_run: dry_run, io: StringIO.new).run
  end

  test "imports households as families with their people" do
    import

    testersons = Family.find_by!(name: "Testerson")
    assert_equal "testerson", testersons.username
    assert_equal [ "12 Oak St", "Mobile", "al", "36695" ], testersons.values_at(:street_address, :city, :state, :zip)
    assert testersons.admin?, "Unit access in TroopTrack makes the family an admin"

    people = testersons.people.index_by(&:first_name)
    assert_equal "adult", people["Pat"].den
    assert_equal "pat@example.com", people["Pat"].email
    assert_equal "2515550100", people["Pat"].phone_number
    assert_equal "900000001", people["Pat"].scouting_america_id
    assert_equal "wolf", people["Sam"].den
    assert_nil people["Sam"].email, "youth never get the parent's email"
    assert_equal "other_youth", people["Robin"].den, "not on the roster, no TroopTrack access"
    assert people.values.all?(&:active?), "everyone imported from TroopTrack is active"
    assert testersons.active?, "Sam is an active Wolf"
  end

  test "uses the placeholder address and matches roster nicknames" do
    result = import

    examples = Family.find_by!(name: "Example (Lee)")
    assert_equal TroopTrackImport::PLACEHOLDER_ADDRESS[:street_address], examples.street_address
    assert_includes result.warnings[:placeholder_address], "Example (Lee)"

    lee = examples.people.find_by!(first_name: "Lee")
    assert_equal "900000003", lee.scouting_america_id
    assert_includes result.warnings[:fuzzy_match], "Lee Example = roster Leland Example"
    assert_equal "kim@example.com", examples.people.find_by!(first_name: "Kim").email
    assert examples.active?, "no youth, but Lee is the Cubmaster"

    gone = Family.find_by!(name: "Gone")
    assert_not gone.active?, "no scout in a den and no leader"
    assert_equal [ "Gone" ], result.warnings[:inactive_family]
  end

  test "imports leadership roles, taking a den leader's den from their family" do
    import

    assert Leadership.exists?(person: Person.find_by!(first_name: "Pat", last_name: "Testerson"), role: :den_leader, den: :wolf)
    assert Leadership.exists?(person: Person.find_by!(first_name: "Lee", last_name: "Example"), role: :cubmaster)
  end

  test "replays the ledger with original dates and checks balances" do
    import

    fund = Fund.find_by!(name: "Pack | 2026-27 | Popcorn")
    family = Family.find_by!(name: "Testerson")
    assert_equal Money.new(7500), fund.balance
    assert_equal Money.new(2500), family.balance

    deposit = fund.ledger_lines.find_by!(code: "deposit")
    assert_equal Date.new(2026, 7, 1), deposit.created_at.to_date
    assert_equal({ "memo" => "Popcorn sales", "payee" => "Council", "check_number" => "1001", "tender_type" => "Check",
                   "categories" => "Deposit", "reconciled" => true, "source" => "trooptrack" }, deposit.metadata)

    # The two legs are a day apart (TroopTrack's year-end close), but they still pair into one transfer.
    transfer = family.ledger_lines.sole
    assert_equal "transfer", transfer.code.to_s
    assert_equal Date.new(2026, 7, 31), transfer.created_at.to_date
  end

  test "archives funds that end at $0" do
    result = import

    den_supplies = Fund.find_by!(name: "Pack | 2025-26 | Den Supplies")
    assert den_supplies.archived?
    assert_equal 2, den_supplies.ledger_lines.count, "its history is kept"
    assert_not Fund.find_by!(name: "Pack | 2026-27 | Popcorn").archived?, "it still holds $75"
    assert_equal [ "Pack | 2025-26 | Den Supplies" ], result.warnings[:archived_fund]
  end

  test "a dry run lists the funds it would archive" do
    result = import(dry_run: true)
    assert_equal [ "Pack | 2025-26 | Den Supplies (would be archived)" ], result.warnings[:archived_fund]
  end

  test "running it again changes nothing" do
    import
    counts = -> { [ Family.count, Person.count, Leadership.count, Fund.count, DoubleEntry::Line.count ] }
    before = counts.call

    import
    assert_equal before, counts.call
  end

  test "a dry run saves nothing" do
    counts = -> { [ Family.count, Person.count, Fund.count, DoubleEntry::Line.count ] }
    before = counts.call
    import(dry_run: true)
    assert_equal before, counts.call
  end

  test "names a missing file" do
    Dir.mktmpdir do |dir|
      error = assert_raises(ArgumentError) { import(dir: dir) }
      assert_match "households.csv", error.message
    end
  end
end
