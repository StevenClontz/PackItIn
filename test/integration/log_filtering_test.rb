require "test_helper"

# Sign-in secrets (codes, link tokens, passwords, identifiers) must never reach the logs.
class LogFilteringTest < ActionDispatch::IntegrationTest
  setup { ActionMailer::Base.deliveries.clear }

  # Everything logged while the block runs.
  def capture_log
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    originals = [ Rails.logger, ActionController::Base.logger, ActiveJob::Base.logger ]
    Rails.logger = ActionController::Base.logger = ActiveJob::Base.logger = logger
    yield
    io.string
  ensure
    Rails.logger, ActionController::Base.logger, ActiveJob::Base.logger = originals
  end

  def sent_mail
    ActionMailer::Base.deliveries.last
  end

  test "the emailed code and link token never reach the log" do
    log = capture_log do
      perform_enqueued_jobs { post email_login_path, params: { family_id: families(:one).id } }
    end
    code = sent_mail.subject[/\d{6}\z/]
    link = sent_mail.text_part.body.to_s[%r{http://\S+/account/sign_in/link\?token=\S+}]
    token = Rack::Utils.parse_query(URI(link).query)["token"]
    assert_match "MailDeliveryJob", log
    assert_no_match(/#{code}/, log)
    assert_not_includes log, token

    log = capture_log do
      get link
      post email_login_link_path, params: { token: token }
    end
    assert_response :redirect
    assert_match "token=[FILTERED]", log
    assert_not_includes log, token
  end

  test "an entered code never reaches the log" do
    post email_login_path, params: { family_id: families(:one).id }
    log = capture_log { post email_login_code_path, params: { code: "123456" } }
    assert_no_match(/123456/, log)
  end

  test "the password sign-in identifier and password never reach the log" do
    log = capture_log { post family_session_path, params: { family: { login: "sam@example.com", password: "password123" } } }
    assert_response :redirect
    assert_not_includes log, "sam@example.com"
    assert_not_includes log, "password123"
  end
end
