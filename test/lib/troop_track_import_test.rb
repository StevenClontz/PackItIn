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

    lee = examples.people.find_by!(first_name: "Leland", nickname: "Lee")
    assert_equal "Lee Example", lee.full_name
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
    assert Leadership.exists?(person: Person.find_by!(nickname: "Lee", last_name: "Example"), role: :cubmaster)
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

  test "imports Scouting America roster details" do
    import

    pat = Person.find_by!(first_name: "Pat", last_name: "Testerson")
    assert_equal [ "Dr", "Quinn", "Jr.", "female", 40 ], pat.values_at(:prefix, :middle_name, :suffix, :gender, :age)
    assert_equal "Dr Pat Quinn Testerson Jr.", pat.formal_name
    assert_equal [ "Current", Date.new(2026, 8, 16), Date.new(2027, 8, 16) ], pat.values_at(:syt_status, :syt_completed_on, :syt_expires_on)
    assert_equal [ "Re-Registered", Date.new(2027, 10, 31) ], pat.values_at(:registration_status, :registration_expires_on)
    assert_equal Date.new(2026, 12, 1), pat.scouting_america_synced_on

    sam = Person.find_by!(first_name: "Sam", last_name: "Testerson")
    assert_equal [ 2, "male", 7 ], sam.values_at(:grade, :gender, :age)
    assert_equal 0, Person.find_by!(first_name: "Ana").grade, "Kindergarten"

    robin = Person.find_by!(first_name: "Robin")
    assert_nil robin.scouting_america_synced_on, "not on the roster"
  end

  test "gives youth roster parent contacts to a household adult, or a placeholder parent" do
    result = import

    # pat@example.com is already Pat's: nothing new.
    assert_equal 1, Person.where(email: "pat@example.com").count

    # joan.gone@ names Joan, who wasn't on the roster and so was imported as Other Youth.
    jo = Person.find_by!(first_name: "Joan", last_name: "Gone")
    assert jo.adult?
    assert_equal [ "joan.gone@example.com", "2515550300" ], jo.values_at(:email, :phone_number)
    assert_includes result.warnings[:parent_contact_matched], "joan.gone@example.com → Joan Gone (Gone), changed from Other Youth to Adult"

    # Ana and Max share a guardian nobody in the household matches: one placeholder parent.
    parents = Family.find_by!(name: "Rivera").people.where(den: :adult)
    assert_equal [ "Parent of Ana Rivera" ], parents.map(&:full_name)
    assert_equal [ "guardian@example.com", "2515550400" ], parents.first.values_at(:email, :phone_number)
    assert parents.first.active?
  end

  test "a renamed placeholder parent and a nicknamed person are found again on re-import" do
    import
    Person.find_by!(email: "guardian@example.com").update!(first_name: "Dana")
    Person.find_by!(first_name: "Leland").update!(scouting_america_id: nil) # found by name, not ID

    assert_no_difference "Person.count" do
      import
    end
    assert Person.exists?(first_name: "Dana", email: "guardian@example.com")
    assert Person.exists?(first_name: "Leland", nickname: "Lee")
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
