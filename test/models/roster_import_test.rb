require "test_helper"
require "csv"

class RosterImportTest < ActiveSupport::TestCase
  COLUMNS = %w[memberid prefix firstname middlename lastname suffix gender positionname gradename rankname programname age
               yptstatus stryptcompletiondate stryptexpirationdate streetaddress city statecode zip9 primaryemail
               pgprimaryemail pgprimaryphone primaryphone expirydtstr registrationstatus].freeze

  def row(**values)
    CSV.generate_line(COLUMNS.map { |column| values[column.to_sym].to_s }, force_quotes: true)
  end

  # A minimal roster row for a fixture person, so they count as on the roster.
  def fixture_row(person)
    row(memberid: person.scouting_america_id, firstname: person.first_name, lastname: person.last_name,
        positionname: person.adult? ? "" : "Youth Member")
  end

  # Every fixture person (except some) plus extra rows, as a full report.
  def roster(*rows, except: [])
    fixture_rows = Person.where.not(scouting_america_id: nil).where.not(id: except.map(&:id)).map { |person| fixture_row(person) }
    "Report: Roster Report\nDate Report Generated: 12/01/2026\n..\n..#{COLUMNS.join(",")}\n#{(fixture_rows + rows).join}"
  end

  def import(text, **options)
    RosterImport.new(text, **options).run
  end

  def new_family_rows
    [
      row(memberid: "SA-500001", firstname: "Pat", lastname: "Newton", positionname: "Den Leader", streetaddress: "9 Bay St",
          city: "Mobile", statecode: "AL", zip9: "366950000", primaryemail: "pat@newton.test", primaryphone: "1-251-555-0900"),
      row(memberid: "SA-500002", firstname: "Kit", lastname: "Newton", positionname: "Youth Member", gradename: "First Grade",
          pgprimaryemail: "pat@newton.test", pgprimaryphone: "001-(251)-555-0900")
    ]
  end

  test "a dry run saves nothing" do
    sam = people(:smith_dad)
    text = roster(row(memberid: sam.scouting_america_id, firstname: "Sam", middlename: "Quinn", lastname: "Smith", positionname: "Cubmaster"),
                  *new_family_rows, except: [ sam ])

    result = nil
    assert_no_difference [ "Person.count", "Family.count", "Leadership.count" ] do
      result = import(text, dry_run: true)
    end
    assert_nil sam.reload.middle_name
    assert_equal 2, result.counts[:people_created]
    assert_equal 1, result.counts[:families_created]
    sam_change = result.changes.find { |change| change.key == "person:#{sam.scouting_america_id}" }
    assert_equal "Middle name: blank → Quinn", sam_change.description
    assert_equal %W[leadership:SA-500001:den_leader person:SA-500001 person:SA-500002], result.listed_changes.map(&:key).sort - [ sam_change.key ]
  end

  test "only the selected changes are made" do
    sam = people(:smith_dad)
    text = roster(row(memberid: sam.scouting_america_id, firstname: "Sam", middlename: "Quinn", lastname: "Smith", positionname: "Cubmaster"),
                  *new_family_rows, except: [ sam ])

    result = import(text, selected: [ "person:SA-500002" ])

    assert_nil sam.reload.middle_name, "Sam's update wasn't picked"
    kit = Person.find_by!(scouting_america_id: "SA-500002")
    assert_equal "Newton", kit.family.name, "a new family for the one picked member"
    assert_not Person.exists?(scouting_america_id: "SA-500001"), "Pat wasn't picked"
    assert_not Person.exists?(first_name: "Parent of Kit"), "the parent contact wasn't picked"
    assert_equal [ "person:SA-500002" ], result.listed_changes.map(&:key)
  end

  test "a new person's leadership role is left out with them" do
    result = import(roster(*new_family_rows), selected: [ "person:SA-500002", "leadership:SA-500001:den_leader" ])

    assert_not Person.exists?(scouting_america_id: "SA-500001")
    assert_equal 0, Leadership.where(role: :den_leader, den: :tiger).joins(:person).where(people: { last_name: "Newton" }).count
    assert_equal 0, result.counts[:leaderships_created]
  end

  test "nothing selected changes nothing but the roster date of people already up to date" do
    text = roster(*new_family_rows)

    assert_no_difference [ "Person.count", "Family.count", "Leadership.count" ] do
      import(text, selected: [])
    end
  end

  test "Scouting America fields overwrite, contacts only fill blanks, and blank cells erase nothing" do
    sam, tom, ben = people(:smith_dad), people(:jones_dad), people(:jones_bear)
    sam.update!(prefix: "Dr")
    text = roster(
      row(memberid: sam.scouting_america_id, firstname: "Sam", middlename: "Quinn", lastname: "Smith", gender: "M", positionname: "Cubmaster",
          yptstatus: "Current", stryptexpirationdate: "08/16/2027", primaryemail: "other@example.com", primaryphone: "1-251-555-0111"),
      row(memberid: tom.scouting_america_id, firstname: "Tom", lastname: "Jones", positionname: "Den Leader", primaryemail: "tom@example.com"),
      row(memberid: ben.scouting_america_id, firstname: "Ben", lastname: "Jones", positionname: "Youth Member", gradename: "Fourth Grade"),
      except: [ sam, tom, ben ]
    )

    import(text)

    sam.reload
    assert_equal [ "Dr", "Quinn", "male", "Current", Date.new(2027, 8, 16) ], [ sam.prefix, sam.middle_name, sam.gender, sam.syt_status, sam.syt_expires_on ]
    assert_equal [ "sam@example.com", "5125551234" ], [ sam.email, sam.phone_number ], "existing contacts are kept"
    assert_equal Date.new(2026, 12, 1), sam.scouting_america_synced_on
    assert_equal "tom@example.com", tom.reload.email, "a blank email is filled"
    assert_equal [ "webelos", 4 ], [ ben.reload.den, ben.grade ], "a youth's den follows their grade"
  end

  test "a new youth joins the family of the adult with their parent email" do
    result = import(roster(row(memberid: "SA-300001", firstname: "Max", lastname: "Smith", positionname: "Youth Member",
                               gradename: "Kindergarten", pgprimaryemail: "SAM@example.com")))

    max = Person.find_by!(scouting_america_id: "SA-300001")
    assert_equal families(:one), max.family
    assert_equal [ "lion", 0 ], [ max.den, max.grade ]
    assert_equal 0, result.counts[:placeholder_parents]
  end

  test "linked new members become one new family, with a den leader role in their child's den" do
    result = import(roster(*new_family_rows))

    family = Family.find_by!(name: "Newton")
    assert_equal [ "newton", "9 Bay St", "Mobile", "al", "36695-0000" ], family.values_at(:username, :street_address, :city, :state, :zip)
    pat, kit = family.people.order(:first_name).to_a.values_at(1, 0)
    assert_equal [ "Pat", "adult", "pat@newton.test", "2515550900" ], [ pat.first_name, pat.den, pat.email, pat.phone_number ]
    assert_equal [ "Kit", "tiger" ], [ kit.first_name, kit.den ]
    assert_equal [ [ "den_leader", "tiger" ] ], pat.leaderships.pluck(:role, :den)
    assert_equal 1, result.counts[:families_created]
    assert_equal 1, result.counts[:leaderships_created]
  end

  test "a youth with no family here gets a new family with a placeholder address and parent" do
    result = import(roster(row(memberid: "SA-600001", firstname: "Ada", lastname: "Lone", positionname: "Youth Member",
                               gradename: "Second Grade", pgprimaryemail: "ada.parent@lone.test")))

    family = Family.find_by!(name: "Lone")
    assert_equal RosterImport::PLACEHOLDER_ADDRESS[:street_address], family.street_address
    parent = family.people.find_by!(first_name: "Parent of Ada")
    assert_equal [ "adult", "ada.parent@lone.test" ], [ parent.den, parent.email ]
    assert_includes result.warnings[:placeholder_address], "Lone"
  end

  test "a roster adult takes over the placeholder parent holding their email" do
    import(roster(row(memberid: "SA-600001", firstname: "Ada", lastname: "Lone", positionname: "Youth Member",
                      gradename: "Second Grade", pgprimaryemail: "ada.parent@lone.test")))

    assert_no_difference "Person.count" do
      import(roster(row(memberid: "SA-600001", firstname: "Ada", lastname: "Lone", positionname: "Youth Member",
                        gradename: "Second Grade", pgprimaryemail: "ada.parent@lone.test"),
                    row(memberid: "SA-600002", firstname: "Grace", lastname: "Lone", positionname: "Committee Member",
                        primaryemail: "ada.parent@lone.test")))
    end

    grace = Person.find_by!(scouting_america_id: "SA-600002")
    assert_equal [ "Grace", "ada.parent@lone.test", "Lone" ], [ grace.first_name, grace.email, grace.family.name ]
    assert_not Person.exists?(first_name: "Parent of Ada")
  end

  test "importing again changes nothing" do
    text = roster(*new_family_rows, row(memberid: "SA-100001", firstname: "Sam", lastname: "Smith", positionname: "Cubmaster"),
                  except: [ people(:smith_dad) ])
    import(text)

    result = nil
    assert_no_difference [ "Person.count", "Family.count", "Leadership.count" ] do
      result = import(text)
    end
    assert_equal 0, result.counts[:people_created] + result.counts[:people_updated] + result.counts[:families_created]
  end

  test "unknown positions are reported" do
    result = import(roster(row(memberid: "SA-100001", firstname: "Sam", lastname: "Smith", positionname: "Popcorn Kernel"), except: [ people(:smith_dad) ]))

    assert_equal [ "Sam Smith: Popcorn Kernel" ], result.warnings[:unknown_position]
  end

  test "duplicates of one roster member are merged into one person" do
    pack_meeting = events(:pack_meeting)
    kept = families(:one).people.create!(first_name: "Robin", last_name: "Quill", den: :adult)
    kept.rsvps.create!(event: pack_meeting, status: :attending)
    dupe = families(:two).people.create!(first_name: "robin", last_name: "QUILL", den: :adult, email: "robin@quill.test", email_opt_out: true)
    dupe.rsvps.create!(event: pack_meeting, status: :not_attending)
    dupe.leaderships.create!(role: :committee_member)
    text = roster(row(memberid: "SA-700001", firstname: "Robin", lastname: "Quill", positionname: "Committee Member"),
                  except: [ people(:jones_bear), people(:jones_dad) ])

    assert_no_difference "Person.count" do
      import(text, dry_run: true)
    end
    assert_no_difference "Person.count" do
      import(text, selected: [ "person:SA-700001" ]) # the merge left out
    end
    assert Person.exists?(dupe.id)

    result = import(text)

    assert_not Person.exists?(dupe.id)
    kept.reload
    assert_equal [ "SA-700001", "robin@quill.test", true ], [ kept.scouting_america_id, kept.email, kept.email_opt_out ]
    assert_equal [ "committee_member" ], kept.leaderships.pluck(:role)
    assert_equal [ "attending" ], kept.rsvps.where(event: pack_meeting).pluck(:status), "the kept person's RSVP wins"
    assert_equal 1, result.counts[:people_merged]
    assert_equal 1, result.warnings[:cross_family_merge].size
  end

  test "lists active members missing from the roster, but not people matched by name" do
    lily = people(:smith_lion)
    robin = families(:one).people.create!(first_name: "Robin", last_name: "Quill", den: :adult)
    robin.leaderships.create!(role: :committee_member)

    result = import(roster(row(memberid: "SA-700001", firstname: "Robin", lastname: "Quill", positionname: "Committee Member"), except: [ lily ]),
                    dry_run: true)

    assert_equal [ lily.id ], result.missing_people.map(&:id)
    assert_equal [ "Lily Smith", "The Example Family", "Lion", "SA-100002" ], result.missing_people.first.to_h.values_at(:name, :family_name, :den_label, :scouting_america_id)
  end

  test "marks only people missing from the roster inactive" do
    lily, sam = people(:smith_lion), people(:smith_dad)

    result = import(roster(except: [ lily ]), deactivate_ids: [ lily.id.to_s, sam.id.to_s ])

    assert_not lily.reload.active?
    assert sam.reload.active?, "Sam is on the roster"
    assert_equal 1, result.counts[:people_deactivated]
  end

  test "rejects files that aren't a roster report" do
    error = assert_raises(RosterImport::Error) { import("name,email\nSam,sam@example.com\n") }
    assert_match "..memberid", error.message
  end
end
