# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :csv, # uploaded rosters (RosterImportsController): names, contacts and addresses
  # Exact keys: the emailed sign-in code, and the sign-in identifier (a username, email or phone number).
  # Anchored so other keys that merely contain these words stay readable.
  /\Acode\z/, /\Alogin\z/
]
