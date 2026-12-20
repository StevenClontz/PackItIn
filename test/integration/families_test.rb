require "test_helper"

class FamiliesTest < ActionDispatch::IntegrationTest
  def sign_in_as(username, password: "password123")
    post family_session_path, params: { family: { login: username, password: password } }
  end

  def assert_denied
    assert_redirected_to root_path
    follow_redirect!
    assert_match "not authorized", response.body
  end

  # --- guests ---

  test "guests are sent to sign in" do
    [ families_path, family_path(families(:one)), new_family_path, edit_family_path(families(:one)) ].each do |path|
      get path
      assert_redirected_to new_family_session_path, "GET #{path}"
    end
  end

  # --- viewing ---

  test "non-admin index shows only their own family, and can't view another family's show page" do
    sign_in_as "examplefamily"

    get families_path
    assert_response :success
    assert_select "a", "The Example Family"
    assert_select "a", text: "The Joneses", count: 0
    assert_select "a", text: "Pack Administrators", count: 0

    get family_path(families(:two))
    assert_denied
  end

  test "admin index shows every family" do
    sign_in_as "adminfamily"

    get families_path
    assert_response :success
    assert_select "a", "The Example Family"
    assert_select "a", "The Joneses"
    assert_select "a", "Pack Administrators"
  end

  test "non-admin index shows only the controls they may use" do
    sign_in_as "examplefamily"
    get families_path

    assert_select "a", text: "New family", count: 0
    assert_select "button", text: "Delete", count: 0
    assert_select "a[href=?]", edit_family_path(families(:one)), count: 1
  end

  test "admin index shows New and Edit everywhere, and no Delete" do
    sign_in_as "adminfamily"
    get families_path

    assert_select "a", text: "New family", count: 1
    assert_select "a[href=?]", edit_family_path(families(:one)), count: 1
    assert_select "a[href=?]", edit_family_path(families(:admin)), count: 1
    assert_select "button", text: "Delete", count: 0
  end

  # --- new / create ---

  test "non-admin cannot open new or create" do
    sign_in_as "examplefamily"

    get new_family_path
    assert_denied

    assert_no_difference "Family.count" do
      post families_path, params: { family: { username: "nope", password: "password123", password_confirmation: "password123", **profile_params } }
    end
    assert_denied
  end

  test "admin creates a family, optionally an admin" do
    sign_in_as "adminfamily"

    get new_family_path
    assert_response :success

    assert_difference "Family.count", 1 do
      post families_path, params: { family: { username: "newbies", password: "password123", password_confirmation: "password123", admin: "1", **profile_params(name: "The Newbies", state: "wa") } }
    end
    created = Family.find_by!(username: "newbies")
    assert_redirected_to family_path(created)
    assert created.admin?
    assert_equal [ "The Newbies", "wa" ], created.values_at(:name, :state)
    assert created.valid_password?("password123")
  end

  test "creating with invalid data re-renders the form" do
    sign_in_as "adminfamily"

    assert_no_difference "Family.count" do
      post families_path, params: { family: { username: "", password: "x", password_confirmation: "y" } }
    end
    assert_response :unprocessable_entity
    assert_select "#error_explanation"
  end

  # --- editing others ---

  test "non-admin cannot edit or update another family" do
    sign_in_as "examplefamily"

    get edit_family_path(families(:two))
    assert_denied

    patch family_path(families(:two)), params: { family: { username: "hijacked" } }
    assert_denied
    assert_equal "joneses", families(:two).reload.username
  end

  test "family show page displays the name and address" do
    sign_in_as "examplefamily"

    get family_path(families(:one))
    assert_response :success
    assert_match "The Example Family", response.body
    assert_match "100 Main St", response.body
    assert_match "Austin, Texas 78701", response.body.squish
  end

  test "family edit form includes the name and address fields" do
    sign_in_as "examplefamily"

    get edit_family_path(families(:one))
    assert_select "input[name=?][value=?]", "family[name]", "The Example Family"
    assert_select "input[name=?][value=?]", "family[zip]", "78701"
    assert_select "select[name=?] option[selected][value=tx]", "family[state]"
    assert_select "select[name=?] option", "family[state]", count: 51
  end

  test "family can update its own name and address" do
    sign_in_as "examplefamily"

    patch family_path(families(:one)), params: { family: profile_params(name: "The Examples", zip: "60601-1234", state: "il") }
    assert_redirected_to family_path(families(:one))
    families(:one).reload
    assert_equal [ "The Examples", "1 Test Rd", "Springfield", "il", "60601-1234" ], families(:one).values_at(:name, :street_address, :city, :state, :zip)
  end

  test "invalid address on update re-renders the form and changes nothing" do
    sign_in_as "examplefamily"

    patch family_path(families(:one)), params: { family: { name: "", zip: "nope" } }
    assert_response :unprocessable_entity
    assert_select "#error_explanation"
    assert_equal "The Example Family", families(:one).reload.name
    assert_equal "78701", families(:one).zip
  end

  test "non-admin cannot change another family's address" do
    sign_in_as "examplefamily"

    patch family_path(families(:two)), params: { family: { city: "Hijacked" } }
    assert_denied
    assert_equal "Denver", families(:two).reload.city
  end

  test "admin can change any family's address" do
    sign_in_as "adminfamily"

    patch family_path(families(:two)), params: { family: { city: "Boulder" } }
    assert_redirected_to family_path(families(:two))
    assert_equal "Boulder", families(:two).reload.city
  end

  test "admin edits another family without a current password" do
    sign_in_as "adminfamily"

    patch family_path(families(:two)), params: { family: { username: "joneses2", password: "newpassword1", password_confirmation: "newpassword1" } }
    assert_redirected_to family_path(families(:two))
    families(:two).reload
    assert_equal "joneses2", families(:two).username
    assert families(:two).valid_password?("newpassword1")
  end

  test "blank password on edit keeps the existing password" do
    sign_in_as "adminfamily"

    patch family_path(families(:two)), params: { family: { username: "joneses2", password: "", password_confirmation: "" } }
    assert_redirected_to family_path(families(:two))
    assert families(:two).reload.valid_password?("password123")
  end

  # --- editing yourself ---

  test "non-admin can rename themselves without a current password" do
    sign_in_as "examplefamily"

    patch family_path(families(:one)), params: { family: { username: "examplefamily2" } }
    assert_redirected_to family_path(families(:one))
    assert_equal "examplefamily2", families(:one).reload.username
  end

  test "family information never needs the current password, however much of it changes" do
    sign_in_as "examplefamily"

    patch family_path(families(:one)), params: { family: {
      username: "examplefamily2", name: "The Examples", street_address: "9 Oak Ln", city: "Dallas", state: "tx", zip: "75201"
    } }
    assert_redirected_to family_path(families(:one))
    families(:one).reload
    assert_equal [ "examplefamily2", "The Examples", "9 Oak Ln", "Dallas", "tx", "75201" ],
                 families(:one).values_at(:username, :name, :street_address, :city, :state, :zip)
    assert families(:one).valid_password?("password123"), "password untouched"
  end

  test "a family's own edit page has no delete or cancel-account control" do
    sign_in_as "examplefamily"

    get edit_family_path(families(:one))
    assert_response :success
    assert_select "button, input[type=submit]", text: /delete|cancel/i, count: 0
    assert_select "main input[name=_method][value=delete]", count: 0 # excludes the nav's unrelated "Log out" control
  end

  test "home page has My Family, not Edit account" do
    sign_in_as "examplefamily"

    get root_path
    assert_select "a[href=?]", family_path(families(:one)), text: "My Family"
    assert_select "a", text: "Edit account", count: 0

    get family_path(families(:one))
    assert_select "a[href=?]", edit_family_path(families(:one)), text: "Edit"
  end

  # --- changing your own password: only through an emailed link ---

  test "a family can't set its own password directly, admin or not" do
    { "examplefamily" => :one, "adminfamily" => :admin }.each do |username, fixture|
      sign_in_as username
      get edit_family_path(families(fixture))
      assert_select "input[name=?]", "family[password]", count: 0

      patch family_path(families(fixture)), params: { family: { name: "Renamed", password: "newpassword1", password_confirmation: "newpassword1" } }
      assert_redirected_to family_path(families(fixture))
      assert_equal "Renamed", families(fixture).reload.name
      assert families(fixture).valid_password?("password123"), "#{username}'s password unchanged"
      delete destroy_family_session_path
    end
  end

  test "an admin editing another family still sees the password fields" do
    sign_in_as "adminfamily"
    get edit_family_path(families(:two))
    assert_select "input[name=?]", "family[password]"
    get family_path(families(:two))
    assert_select "form[action=?]", password_reset_family_path(families(:two)), count: 0
  end

  test "your own family page emails your adults a link to change the password" do
    sign_in_as "examplefamily"
    get family_path(families(:one))
    assert_select "form[action=?] button", password_reset_family_path(families(:one)), text: /Email me a link/

    assert_enqueued_emails 1 do
      post password_reset_family_path(families(:one))
    end
    assert_redirected_to family_path(families(:one))
    follow_redirect!
    assert_match "emailed a link to change your password", response.body
    assert_not_nil families(:one).reload.reset_password_token

    perform_enqueued_jobs
    assert_equal [ "sam@example.com" ], ActionMailer::Base.deliveries.last.to
  end

  test "a family with no adult email is told to add one" do
    sign_in_as "joneses"
    assert_no_enqueued_emails do
      post password_reset_family_path(families(:two))
    end
    assert_redirected_to family_path(families(:two))
    follow_redirect!
    assert_match "Add an adult", response.body
  end

  test "nobody can email another family's password link, not even an admin" do
    people(:jones_dad).update!(email: "tom@example.com")
    [ "examplefamily", "adminfamily" ].each do |username|
      sign_in_as username
      assert_no_enqueued_emails do
        post password_reset_family_path(families(:two))
      end
      assert_redirected_to root_path
      delete destroy_family_session_path
    end
    assert_nil families(:two).reload.reset_password_token
  end

  # --- hiding from the login page list ---

  test "a family can hide itself from the login list, and an admin can hide another family" do
    sign_in_as "examplefamily"
    get edit_family_path(families(:one))
    assert_select "input[type=checkbox][name=?]", "family[hidden_from_login_list]"
    patch family_path(families(:one)), params: { family: { hidden_from_login_list: "1" } }
    assert families(:one).reload.hidden_from_login_list?
    follow_redirect!
    assert_select "dd", "Hidden (password only)"
    delete destroy_family_session_path

    sign_in_as "adminfamily"
    patch family_path(families(:two)), params: { family: { hidden_from_login_list: "1" } }
    assert families(:two).reload.hidden_from_login_list?
    get family_path(families(:one))
    assert_select "dd", "Hidden (password only)"
    get family_path(families(:admin))
    assert_select "dd", "Listed"
  end

  # --- the admin flag ---

  test "non-admin cannot grant themselves admin" do
    sign_in_as "examplefamily"

    patch family_path(families(:one)), params: { family: { username: "examplefamily", admin: "1" } }
    assert_not families(:one).reload.admin?
  end

  test "admin can promote and demote another family" do
    sign_in_as "adminfamily"

    patch family_path(families(:two)), params: { family: { admin: "1" } }
    assert families(:two).reload.admin?

    patch family_path(families(:two)), params: { family: { admin: "0" } }
    assert_not families(:two).reload.admin?
  end

  test "admin cannot demote themselves and sees no admin checkbox on their own form" do
    sign_in_as "adminfamily"

    get edit_family_path(families(:admin))
    assert_select "input[type=checkbox][name=?]", "family[admin]", count: 0

    patch family_path(families(:admin)), params: { family: { username: "adminfamily", admin: "0" } }
    assert families(:admin).reload.admin?

    get edit_family_path(families(:two))
    assert_select "input[type=checkbox][name=?]", "family[admin]", count: 1
  end

  # --- no destroy ---

  test "families can't be deleted, not even by an admin" do
    sign_in_as "adminfamily"
    get family_path(families(:two))
    assert_select "form[action=?]", family_path(families(:two)), count: 0

    assert_no_difference [ "Family.count", "Person.count" ] do
      delete family_path(families(:two))
    end
    assert_response :not_found
  end

  # --- Devise only signs in and out, under /account ---

  test "devise pages live under /account" do
    assert_equal "/account/sign_in", new_family_session_path
  end
end
