# frozen_string_literal: true

# Password sign-in. Usernames are easy to guess (family names are listed on the login page, and any
# person's email or phone works too), so attempts are throttled per IP here and per account by
# Devise :lockable (see Family).
class Families::SessionsController < Devise::SessionsController
  rate_limit to: 10, within: 5.minutes, only: :create,
             with: -> { redirect_to new_family_session_path, alert: "Too many sign-in attempts. Please try again in a few minutes." }
end
