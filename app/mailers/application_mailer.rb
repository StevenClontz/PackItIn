class ApplicationMailer < ActionMailer::Base
  default from: -> { ENV.fetch("MAIL_FROM", "Pack It In <no-reply@example.com>") },
          reply_to: -> { ENV["MAIL_REPLY_TO"].presence }
  layout "mailer"
  helper :application, :events
end
