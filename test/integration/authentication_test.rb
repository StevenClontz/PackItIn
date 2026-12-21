require "test_helper"

class AuthenticationTest < ActionDispatch::IntegrationTest
  test "home page is public" do
    get root_path
    assert_response :success
    assert_select "a", "Log in"
  end

  # --- only admins create families: there is no sign-up ---

  test "home page has no sign up link" do
    get root_path
    assert_select "a", text: /sign up/i, count: 0
  end

  test "sign up routes do not exist" do
    assert_no_difference "Family.count" do
      get "/account/sign_up"
      assert_response :not_found

      post "/account", params: { family: { username: "brandnew", password: "password123", password_confirmation: "password123", **profile_params } }
      assert_response :not_found

      get "/account/cancel"
      assert_response :not_found
    end
  end

  test "sign in page has no sign up link" do
    get new_family_session_path
    assert_select "a", text: /sign up/i, count: 0
  end

  test "sign in and sign out" do
    post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
    assert_redirected_to root_path
    follow_redirect!
    assert_match "examplefamily", response.body

    delete destroy_family_session_path
    assert_redirected_to root_path
    follow_redirect!
    assert_select "a", "Log in"
  end

  test "a signed-in family visiting the sign-in page is redirected home" do
    post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }

    get new_family_session_path
    assert_redirected_to root_path

    post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
    assert_redirected_to root_path
  end


  test "username sign in is case insensitive" do
    post family_session_path, params: { family: { login: "ExampleFamily", password: "password123" } }
    assert_redirected_to root_path
  end

  test "wrong password is rejected" do
    post family_session_path, params: { family: { login: "examplefamily", password: "nope" } }
    assert_response :unprocessable_entity
  end

  # --- sign in with a person's email or phone number ---

  test "sign in with a person's email" do
    post family_session_path, params: { family: { login: "Sam@Example.com", password: "password123" } }
    assert_redirected_to root_path
    follow_redirect!
    assert_match "examplefamily", response.body
  end

  test "sign in with a person's phone number, with or without punctuation" do
    [ "5125551234", "(512) 555-1234", "512-555-1234" ].each do |phone|
      post family_session_path, params: { family: { login: phone, password: "password123" } }
      assert_redirected_to root_path
      delete destroy_family_session_path
    end
  end

  test "sign in with a person's email resolves to that person's family, not another one" do
    post family_session_path, params: { family: { login: "sam@example.com", password: "password123" } }
    follow_redirect!
    assert_match "examplefamily", response.body
    assert_no_match "joneses", response.body
  end

  test "an identifier that matches no username, email, or phone number is rejected" do
    post family_session_path, params: { family: { login: "nobody@example.com", password: "password123" } }
    assert_response :unprocessable_entity
  end

  test "a blank identifier is rejected" do
    post family_session_path, params: { family: { login: "", password: "password123" } }
    assert_response :unprocessable_entity
  end

  # --- brute-force protection: a per-IP rate limit and a per-account lockout ---

  def wrong_password(login = "examplefamily")
    post family_session_path, params: { family: { login: login, password: "wrong-password" } }
  end

  def assert_signed_in
    get root_path
    assert_select "a", text: "Log in", count: 0
  end

  def assert_not_signed_in
    get root_path
    assert_select "a", "Log in"
  end

  test "password sign-in is rate limited per IP" do
    # Tests use a null cache store, which never counts; pretend this IP is already over the limit.
    store = ActionController::Base.cache_store
    store.define_singleton_method(:increment) { |*| 100 }
    begin
      post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
    ensure
      store.singleton_class.remove_method(:increment)
    end
    assert_redirected_to new_family_session_path
    follow_redirect!
    assert_select "p", /Too many sign-in attempts/
    assert_not_signed_in
  end

  test "repeated wrong passwords lock the account for an hour" do
    Devise.maximum_attempts.times { wrong_password }
    assert families(:one).reload.access_locked?

    post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
    assert_response :unprocessable_content
    assert_select "p", I18n.t("devise.failure.invalid")
    assert_not_signed_in

    travel Devise.unlock_in + 1.minute do
      post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
      assert_redirected_to root_path
      assert_equal 0, families(:one).reload.failed_attempts
    end
  end

  test "failed sign-ins look the same whether or not the identifier belongs to a family, even once locked" do
    wrong_password("nobody@example.com")
    assert_response :unprocessable_content
    assert_select "p", I18n.t("devise.failure.invalid")

    (Devise.maximum_attempts + 1).times do |i|
      wrong_password("sam@example.com")
      assert_response :unprocessable_content
      assert_select "p", { text: I18n.t("devise.failure.invalid") }, "attempt #{i + 1}"
      assert_no_match(/one more attempt|Too many failed/, response.body)
    end
    assert families(:one).reload.access_locked?
  end

  test "the lockout counts against the family whichever identifier is used" do
    Devise.maximum_attempts.times { |i| wrong_password(i.even? ? "sam@example.com" : "5125551234") }
    assert families(:one).reload.access_locked?
  end

  test "a successful sign-in resets the failed attempt count" do
    (Devise.maximum_attempts - 1).times { wrong_password }
    post family_session_path, params: { family: { login: "examplefamily", password: "password123" } }
    assert_redirected_to root_path
    assert_equal 0, families(:one).reload.failed_attempts
  end

  test "a locked family can still sign in with an emailed code, which clears the lock" do
    families(:one).lock_access!
    perform_enqueued_jobs { post email_login_path, params: { family_id: families(:one).id } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}\z/]

    post email_login_code_path, params: { code: code }
    assert_redirected_to root_path
    assert_signed_in
    family = families(:one).reload
    assert_not family.access_locked?
    assert_equal 0, family.failed_attempts
  end

  # Families are created and edited through FamiliesController; Devise only signs in and out.
  test "there are no Devise routes to edit or delete an account" do
    assert_no_difference "Family.count" do
      [ nil, "examplefamily", "adminfamily" ].each do |username|
        post family_session_path, params: { family: { login: username, password: "password123" } } if username

        get "/account/edit"
        assert_response :not_found, "GET /account/edit as #{username.inspect}"
        [ :patch, :put, :delete ].each do |verb|
          public_send(verb, "/account", params: { family: { name: "Hijacked" } })
          assert_response :not_found, "#{verb.upcase} /account as #{username.inspect}"
        end
        assert_equal "The Example Family", families(:one).reload.name

        delete destroy_family_session_path if username
      end
    end
  end
end
