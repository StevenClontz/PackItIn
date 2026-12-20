# Mail jobs carry sign-in codes, login link tokens and Devise reset tokens as plain positional arguments,
# which parameter filtering can't catch, so don't log job arguments for mail at all.
ActiveSupport.on_load(:action_mailer) do
  ActionMailer::MailDeliveryJob.log_arguments = false
end
