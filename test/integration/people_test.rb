require "test_helper"

class PeopleTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  def valid_person_params
    { person: { first_name: "Newt", last_name: "Smith", den: "tiger" } }
  end

  # --- guests ---

  test "guests are sent to sign in" do
    [
      family_path(families(:one)), new_family_person_path(families(:one)),
      person_path(people(:smith_dad)), edit_person_path(people(:smith_dad))
    ].each do |path|
      get path
      assert_redirected_to new_family_session_path, "GET #{path}"
    end

    assert_no_difference "Person.count" do
      post family_people_path(families(:one)), params: valid_person_params
      patch person_path(people(:smith_dad)), params: { person: { first_name: "X" } }
      delete person_path(people(:smith_dad))
    end
    assert_equal "Sam", people(:smith_dad).reload.first_name
  end

  # --- non-admin: read only, own family only ---

  test "non-admin sees their own family's people, with no controls" do
    sign_in_as "examplefamily"

    get family_path(families(:one))
    assert_response :success
    assert_select "a", "Sam Smith"
    assert_select "a", "Lily Smith"
    assert_select "span", "Lion"
    assert_select "a", text: "Add person", count: 0
    assert_select "ul a", text: "Edit", count: 0
    assert_select "ul button", text: "Delete", count: 0
    assert_select "a", text: "Ben Jones", count: 0

    get person_path(people(:smith_lion))
    assert_response :success
    assert_match "Lily Smith", response.body
    assert_select "a", text: "Edit", count: 0
    assert_select "button", text: "Delete", count: 0
  end

  test "non-admin cannot see another family's people" do
    sign_in_as "examplefamily"

    get family_path(families(:two))
    assert_denied

    get person_path(people(:jones_bear))
    assert_denied
  end

  test "non-admin cannot add, edit or delete anyone's people" do
    sign_in_as "examplefamily"

    [ families(:one), families(:two) ].each do |family|
      get new_family_person_path(family)
      assert_denied
    end
    [ people(:smith_dad), people(:jones_bear) ].each do |person|
      get edit_person_path(person)
      assert_denied
    end

    assert_no_difference "Person.count" do
      post family_people_path(families(:one)), params: valid_person_params
      assert_denied
      post family_people_path(families(:two)), params: valid_person_params
      assert_denied
      delete person_path(people(:smith_dad))
      assert_denied
      delete person_path(people(:jones_bear))
      assert_denied
    end

    patch person_path(people(:smith_dad)), params: { person: { first_name: "Changed" } }
    assert_denied
    assert_equal "Sam", people(:smith_dad).reload.first_name
  end

  # --- admin: everything, for any family ---

  test "admin sees and links to any family's people with all controls" do
    sign_in_as "adminfamily"

    get family_path(families(:two))
    assert_response :success
    assert_select "a", "Ben Jones"
    assert_select "a", text: "Add person", count: 1
    assert_select "a[href=?]", edit_person_path(people(:jones_bear)), text: "Edit"
    assert_select "form[action=?] button", person_path(people(:jones_bear)), text: "Delete"
  end

  test "admin adds a person to any family" do
    sign_in_as "adminfamily"

    get new_family_person_path(families(:two))
    assert_response :success
    assert_select "select[name=?] option", "person[den]", count: 9 # prompt + 8 dens
    assert_select "option", "AOL"

    assert_difference -> { families(:two).people.count }, 1 do
      post family_people_path(families(:two)), params: valid_person_params
    end
    assert_redirected_to family_path(families(:two))
    person = families(:two).people.find_by!(first_name: "Newt")
    assert_equal "Smith", person.last_name
    assert person.tiger?
  end

  test "admin edits and deletes a person in any family" do
    sign_in_as "adminfamily"

    get edit_person_path(people(:jones_bear))
    assert_response :success
    assert_select "option[selected][value=bear]"

    patch person_path(people(:jones_bear)), params: { person: { first_name: "Benny", den: "webelos" } }
    assert_redirected_to family_path(families(:two))
    people(:jones_bear).reload
    assert_equal "Benny", people(:jones_bear).first_name
    assert people(:jones_bear).webelos?

    assert_difference "Person.count", -1 do
      delete person_path(people(:jones_bear))
    end
    assert_redirected_to family_path(families(:two))
    assert_response :see_other
  end

  test "admin sets a person's Scouting America ID" do
    sign_in_as "adminfamily"
    newt = families(:one).people.create!(first_name: "Newt", last_name: "Smith", den: "tiger")

    get person_path(newt)
    assert_select "dt", "Scouting America ID"
    assert_select "dd", "—"

    patch person_path(newt), params: { person: { scouting_america_id: "SA-999999" } }
    assert_redirected_to family_path(families(:one))
    assert_equal "SA-999999", newt.reload.scouting_america_id

    get person_path(newt)
    assert_select "dd", "SA-999999"
  end

  test "the family cannot be reassigned through params" do
    sign_in_as "adminfamily"

    patch person_path(people(:jones_bear)), params: { person: { family_id: families(:one).id, first_name: "Ben" } }
    assert_equal families(:two), people(:jones_bear).reload.family
  end

  test "invalid input re-renders the form" do
    sign_in_as "adminfamily"

    assert_no_difference "Person.count" do
      post family_people_path(families(:one)), params: { person: { first_name: "", last_name: "Smith", den: "" } }
    end
    assert_response :unprocessable_entity
    assert_select "#error_explanation"

    assert_no_difference "Person.count" do
      post family_people_path(families(:one)), params: { person: { first_name: "A", last_name: "B", den: "dragon" } }
    end
    assert_response :unprocessable_entity

    patch person_path(people(:smith_dad)), params: { person: { last_name: "" } }
    assert_response :unprocessable_entity
    assert_equal "Smith", people(:smith_dad).reload.last_name
  end

  test "deleting a family through the app removes its people" do
    sign_in_as "adminfamily"

    assert_difference "Person.count", -2 do
      delete family_path(families(:one))
    end
  end

  # --- den badges ---

  test "the person page heading shows their den" do
    sign_in_as "examplefamily"

    get person_path(people(:smith_lion))
    assert_select "h2", text: /Lily Smith\s*Lion/ do
      assert_select "span.rounded-full", text: "Lion"
    end
    assert_select "dt", "Den"
  end

  test "the people list shows one den badge per person" do
    sign_in_as "examplefamily"

    get family_path(families(:one))
    assert_select "li", 2
    assert_select "li span.rounded-full", 2
    assert_select "li", text: /Sam Smith\s*Adult \(Lion\)/
    assert_select "li", text: /Lily Smith\s*Lion/
  end

  test "the person page shows name details and the Scouting America records" do
    people(:smith_dad).update!(prefix: "Dr", middle_name: "Lee", suffix: "Jr.", nickname: "Sammy", gender: :male, age: 41,
                               registration_status: "Re-Registered", registration_expires_on: Date.new(2027, 10, 31),
                               syt_status: "Expired", syt_expires_on: Date.new(2020, 1, 1), scouting_america_synced_on: Date.new(2026, 12, 13))
    sign_in_as "adminfamily"

    get person_path(people(:smith_dad))
    assert_select "h2", /Sammy Smith/
    assert_select "#formal_name", "Dr Sam Lee Smith Jr."
    assert_select "#scouting_america .scouting-america-note", /as of December 13, 2026.*Keep this information updated at\s+my.scouting.org/m
    assert_select "#scouting_america dd", "Re-Registered"
    assert_select "#scouting_america .expired", /January 1, 2020/
  end

  test "admin edits the new person fields" do
    sign_in_as "adminfamily"

    get edit_person_path(people(:smith_lion))
    assert_select "#scouting_america_fields legend", "Scouting America records"

    patch person_path(people(:smith_lion)), params: { person: {
      nickname: "Lil", middle_name: "Rose", gender: "female", age: "6", grade: "0",
      syt_status: "Never Taken", registration_status: "New", registration_expires_on: "2027-09-30"
    } }
    assert_redirected_to family_path(families(:one))

    lily = people(:smith_lion).reload
    assert_equal [ "Lil", "Rose", "female", 6, 0, "New", Date.new(2027, 9, 30) ],
                 lily.values_at(:nickname, :middle_name, :gender, :age, :grade, :registration_status, :registration_expires_on)
    assert_equal "Lil Smith", lily.full_name
    assert_equal "Kindergarten", lily.grade_label
  end
end
