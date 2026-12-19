require "test_helper"

class RosterImportsTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def roster_file
    fixture_file_upload("roster_import.csv", "text/csv")
  end

  test "guests are sent to sign in" do
    get new_roster_import_path
    assert_redirected_to new_family_session_path
  end

  test "non-admins can't import" do
    sign_in_as "examplefamily"

    get new_roster_import_path
    assert_redirected_to root_path

    assert_no_difference "Person.count" do
      post roster_import_path, params: { roster_csv: file_fixture("roster_import.csv").read, confirm: "1" }
    end
    assert_redirected_to root_path
  end

  test "admins preview a roster, then import it and mark who's missing inactive" do
    sign_in_as "adminfamily"
    get families_path
    assert_select "a[href=?]", new_roster_import_path, "Import roster"

    get new_roster_import_path
    assert_response :success

    assert_no_difference [ "Person.count", "Family.count" ] do
      post roster_import_path, params: { roster_file: roster_file }
    end
    assert_response :success
    assert_match "Nothing has been saved yet", response.body
    assert_select "td", "Pat Newton"
    lily, ben = people(:smith_lion), people(:jones_bear)
    assert_select "input[type=checkbox][name='person_ids[]'][value=?]", lily.id.to_s
    assert_select "input[type=checkbox][name='person_ids[]'][value=?]", people(:smith_dad).id.to_s, count: 0
    csv = css_select("input[name=roster_csv]").first["value"]

    assert_difference "Person.count" => 2, "Family.count" => 1 do
      post roster_import_path, params: { roster_csv: csv, confirm: "1", person_ids: [ lily.id ] }
    end
    assert_response :success
    assert_match "Roster imported", response.body
    assert_not lily.reload.active?
    assert ben.reload.active?, "only ticked people are marked inactive"
    assert_equal "Quinn", people(:smith_dad).reload.middle_name
  end

  test "a file that isn't a roster shows an error" do
    sign_in_as "adminfamily"

    post roster_import_path, params: { roster_file: fixture_file_upload("notes.txt", "text/plain") }

    assert_response :unprocessable_content
    assert_match "Roster Report", response.body
  end
end
