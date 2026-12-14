require "test_helper"

# MAIL_REPLY_TO lets mail come from a send-only address while replies go to a real inbox.
class ReplyToTest < ActionMailer::TestCase
  teardown { ENV.delete("MAIL_REPLY_TO") }

  test "without MAIL_REPLY_TO, app mail has no separate reply-to" do
    mail = LoginMailer.sign_in(families(:one), "123456", "token")
    assert_nil mail.reply_to
  end

  test "app mail replies go to MAIL_REPLY_TO" do
    ENV["MAIL_REPLY_TO"] = "info@example.org"
    mail = LoginMailer.sign_in(families(:one), "123456", "token")
    assert_equal [ "info@example.org" ], mail.reply_to
  end

  test "Devise account mail replies go to MAIL_REPLY_TO" do
    ENV["MAIL_REPLY_TO"] = "info@example.org"
    perform_enqueued_jobs { families(:one).send_reset_password_instructions }
    assert_equal [ "info@example.org" ], ActionMailer::Base.deliveries.last.reply_to
  end
end
