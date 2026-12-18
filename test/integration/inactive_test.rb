require "test_helper"

# Inactive people, and families with no active scout in a den or unit leader, are tucked away in <details> blocks.
class InactiveTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  # The Nguyens' scouts (Anna, Webelos; Kai, AOL) leave. Linh holds no leadership role, so the family becomes inactive.
  def deactivate_nguyen_scouts
    people(:nguyen_webelos).update!(active: false)
    people(:nguyen_aol).update!(active: false)
  end

  test "families index tucks inactive families away" do
    deactivate_nguyen_scouts
    sign_in_as "adminfamily"

    get families_path
    assert_select "details.inactive summary", /Inactive families/
    assert_select "details.inactive a", "The Nguyens"
    assert_select "details.inactive a", "Pack Administrators" # no people at all
    assert_select "details.inactive a", { text: "The Example Family", count: 0 }
    assert_select "a", "The Example Family"
  end

  test "family page marks an inactive family and tucks away inactive people" do
    deactivate_nguyen_scouts
    sign_in_as "adminfamily"

    get family_path(families(:four))
    assert_select "#inactive_family"
    assert_select "details.inactive summary", "Inactive people (2)"
    assert_select "details.inactive a", "Anna Nguyen"
    assert_select "details.inactive a", { text: "Linh Nguyen", count: 0 }

    get family_path(families(:one))
    assert_select "#inactive_family", count: 0
    assert_select "details.inactive", count: 0
  end

  test "dens page lists inactive people only in the inactive section" do
    deactivate_nguyen_scouts
    sign_in_as "adminfamily"

    get dens_path
    assert_select "#den_webelos", text: /Anna Nguyen/, count: 0
    assert_select "#inactive details summary", "Inactive people (2)"
    assert_select "#inactive li", /Anna Nguyen/
  end

  test "funds page tucks away inactive Scout Accounts" do
    deactivate_nguyen_scouts
    sign_in_as "adminfamily"

    get funds_path
    assert_select "details.inactive summary", /Inactive Scout Accounts/
    assert_select "details.inactive a", "The Nguyens"
    assert_select "details.inactive a", { text: "The Example Family", count: 0 }
  end

  test "RSVP form hides inactive people who haven't responded" do
    people(:smith_lion).update!(active: false)
    sign_in_as "examplefamily"

    get event_path(events(:campout))
    assert_select "legend", "Sam Smith"
    assert_select "legend", { text: "Lily Smith", count: 0 }

    get event_path(events(:pack_meeting)) # Lily already answered "maybe" here
    assert_select "legend", "Lily Smith"
  end

  test "new transaction lists inactive Scout Accounts last" do
    deactivate_nguyen_scouts
    sign_in_as "adminfamily"

    get new_ledger_transaction_path
    labels = css_select("select[name='ledger_transaction[to]'] option").map(&:text).grep(/\AScout Account/)
    assert_equal "Scout Account: The Nguyens (inactive) — $0.00", labels.find { |label| label.include?("Nguyens") }
    assert_equal labels.reject { |label| label.end_with?("(inactive)") } + labels.select { |label| label.end_with?("(inactive)") }, labels
  end

  test "sign-in lists inactive families last, in their own group" do
    deactivate_nguyen_scouts
    people(:nguyen_mom).update!(email: "linh@example.com")

    get new_family_session_path
    assert_select "select[name=family_id] > optgroup[label='Inactive families'] > option", "The Nguyens"
    assert_select "select[name=family_id] > option", "The Example Family"
    assert_select "select[name=family_id] > option", { text: "The Nguyens", count: 0 }
  end

  test "event form labels an inactive contact" do
    events(:campout).update!(contact: people(:smith_dad))
    people(:smith_dad).update!(active: false)
    sign_in_as "adminfamily"

    get edit_event_path(events(:campout))
    assert_select "select[name='event[contact_id]'] option[selected]", /Sam Smith .*\(inactive\)/
  end

  test "a unit leader keeps the family active" do
    people(:jones_bear).update!(active: false) # Tom Jones is still a pack leader
    sign_in_as "adminfamily"

    get families_path
    assert_select "details.inactive a", { text: "The Joneses", count: 0 }
    assert_select "a", "The Joneses"
  end

  test "admin can mark a person inactive" do
    sign_in_as "adminfamily"

    get edit_person_path(people(:jones_bear))
    assert_select "input[type=checkbox][name='person[active]'][checked]"

    patch person_path(people(:jones_bear)), params: { person: { active: "0" } }
    assert_redirected_to family_path(families(:two))
    assert_not people(:jones_bear).reload.active?
  end
end
