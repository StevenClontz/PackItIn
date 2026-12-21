class Family < ApplicationRecord
  # No :validatable (requires an email column) and no email-based modules
  # (:recoverable, :confirmable); validations are declared below.
  # :lockable locks password sign-in after repeated failures (see config.maximum_attempts) and unlocks on a timer.
  devise :database_authenticatable, :rememberable, :recoverable, :lockable

  include HasLedgerAccount

  # A Stripe customer (Pay gem) for paying through Stripe; see OnlinePayment.
  pay_customer default_payment_processor: :stripe

  has_many :people, dependent: :destroy
  # Completed ones credited the Scout Account, so HasLedgerAccount already blocks deleting the family.
  has_many :online_payments, dependent: :destroy
  # Receipts are money history too (a reimbursement records one as its ledger detail), so they block deleting the family.
  has_many :receipts, dependent: :restrict_with_error

  # Not a DB column: the sign-in form's identifier field, which accepts a username or a person's
  # email/phone number (see .find_for_database_authentication and config.authentication_keys).
  attr_accessor :login

  # Prefixed because bare postal codes collide with ActiveRecord methods (`or`, `id`).
  enum :state, {
    al: 0, ak: 1, az: 2, ar: 3, ca: 4, co: 5, ct: 6, de: 7, dc: 8, fl: 9, ga: 10, hi: 11, id: 12,
    il: 13, in: 14, ia: 15, ks: 16, ky: 17, la: 18, me: 19, md: 20, ma: 21, mi: 22, mn: 23, ms: 24,
    mo: 25, mt: 26, ne: 27, nv: 28, nh: 29, nj: 30, nm: 31, ny: 32, nc: 33, nd: 34, oh: 35, ok: 36,
    or: 37, pa: 38, ri: 39, sc: 40, sd: 41, tn: 42, tx: 43, ut: 44, vt: 45, va: 46, wa: 47, wv: 48,
    wi: 49, wy: 50
  }, prefix: true, validate: true

  validates :username, presence: true,
                       uniqueness: { case_sensitive: false },
                       length: { in: 3..30 },
                       format: { with: /\A[a-z0-9_.-]+\z/i, message: "may only contain letters, numbers, underscores, periods and hyphens" }
  validates :name, :street_address, :city, :state, :zip, presence: true
  validates :zip, format: { with: /\A\d{5}(-\d{4})?\z/, message: "must be a 5-digit ZIP or ZIP+4" }, allow_blank: true
  validates :password, presence: true, confirmation: true, length: { in: Devise.password_length }, if: :password_required?

  scope :non_admin, -> { where(admin: false) }

  # A family is active while it has an active scout in a den or an active unit leader (Person.active_members);
  # otherwise its records are tucked away.
  scope :active, -> { where(id: Person.active_members.select(:family_id)) }
  scope :inactive, -> { where.not(id: Person.active_members.select(:family_id)) }

  # Splits families (in their given order) into [active, inactive] with one query for the active ids.
  def self.partition_by_active(families)
    active_ids = Family.active.ids.to_set
    families.partition { |family| active_ids.include?(family.id) }
  end

  # Emailed sign-in: choose the family on the sign-in page, and its adults get a 6-digit code and
  # a link (Families::EmailLoginsController). Either one signs the family in once.
  LOGIN_CODE_TTL = 15.minutes
  MAX_LOGIN_CODE_ATTEMPTS = 5
  LOGIN_CODE_RESEND_WAIT = 1.minute
  # Per-family limits, whatever IPs the requests come from: how many codes a family is sent, and how many
  # wrong codes (across all of them) are tried, in an hour. A new code doesn't reset either count.
  LOGIN_CODE_WINDOW = 1.hour
  MAX_LOGIN_CODES_PER_WINDOW = 5
  MAX_LOGIN_CODE_FAILURES_PER_WINDOW = 10

  # Families listed on the login page that can be sent a code: an active adult with an email address
  # (see #email_addresses), and not hidden from the list by choice (those sign in with a password).
  scope :email_login_eligible, -> { where(hidden_from_login_list: false, id: Person.active.adult.where.not(email: nil).select(:family_id)) }

  # Tied to login_code_sent_at, so the link dies once it's used, a newer code is sent, or it expires.
  generates_token_for :email_login, expires_in: LOGIN_CODE_TTL do
    login_code_sent_at
  end

  # Devise calls this to look up the resource being signed in. It's overridden (rather than just
  # listing :email/:phone_number in config.authentication_keys) because those fields live on
  # Person, not Family: a match resolves to that person's family. Only active people count: a former
  # guardian's email or phone no longer identifies the family.
  def self.find_for_database_authentication(warden_conditions)
    login = warden_conditions[:login].to_s.strip
    return nil if login.blank?

    # Non-numeric input has no phone number: never look up a blank one, whatever rows hold.
    phone_number = Person.normalize_phone_number(login).presence

    find_by("lower(username) = ?", login.downcase) ||
      Person.active.find_by("lower(email) = ?", login.downcase)&.family ||
      (Person.active.find_by(phone_number: phone_number)&.family if phone_number)
  end

  # Computed from people (works on preloaded people), so it never drifts from them. See .active.
  def active?
    people.any?(&:active_member?)
  end

  # [[label, value], ...] for the state <select>.
  def self.state_options
    states.keys.map { |state| [ I18n.t("families.states.#{state}"), state ] }
  end

  def state_label
    I18n.t("families.states.#{state}") if state
  end

  # How many of the latest Scout Account lines its digest shows (home page and family page).
  RECENT_ACTIVITY = 5

  # A family's money account is called its Scout Account in the UI.
  def ledger_account_label
    "Scout Account"
  end

  # Where the family's account mail (sign-in codes, password resets, Stripe receipts) goes: its active adults'
  # email addresses. Youth and inactive (former) adults never get account mail.
  def email_addresses
    people.select { |person| person.active? && person.adult? && person.email.present? }.map(&:email)
  end

  # Stripe's receipt address for the family's Stripe customer (Pay calls this); families have no email of their own.
  def email
    email_addresses.first
  end

  # The adults who get pack announcements and reminders (see Person.notifiable).
  def notifiable_people
    people.notifiable
  end

  # Devise mail (password resets) goes out through the job queue rather than during the request.
  def send_devise_notification(notification, *args)
    devise_mailer.send(notification, self, *args).deliver_later
  end

  # Starts a fresh emailed sign-in, replacing any earlier code and link, and returns the new code.
  # Only a digest is stored.
  def start_email_login!
    code = format("%06d", SecureRandom.random_number(1_000_000))
    # floor(6): the DB keeps microseconds, and the link token must match the reloaded value.
    now = Time.current.floor(6)
    window = if login_code_window_current?
      { login_codes_sent_in_window: login_codes_sent_in_window + 1 }
    else
      { login_code_window_started_at: now, login_codes_sent_in_window: 1, login_code_failures_in_window: 0 }
    end
    update_columns(login_code_digest: login_code_digest_for(code), login_code_sent_at: now, login_code_attempts: 0, **window)
    code
  end

  # This family has been sent as many codes as it may get this hour.
  def login_codes_exhausted?
    login_code_window_current? && login_codes_sent_in_window >= MAX_LOGIN_CODES_PER_WINDOW
  end

  # Too many wrong codes this hour: no code works until the hour is up (the emailed link still does).
  def login_code_guesses_exhausted?
    login_code_window_current? && login_code_failures_in_window >= MAX_LOGIN_CODE_FAILURES_PER_WINDOW
  end

  def login_code_pending?
    login_code_digest.present? && login_code_sent_at&.after?(LOGIN_CODE_TTL.ago) && login_code_attempts < MAX_LOGIN_CODE_ATTEMPTS
  end

  def recently_sent_login_code?
    login_code_resend_wait.positive?
  end

  # Whole seconds until another code can be sent (0 when one can be sent now).
  def login_code_resend_wait
    return 0 if login_code_sent_at.nil?

    (login_code_sent_at + LOGIN_CODE_RESEND_WAIT - Time.current).ceil.clamp(0..)
  end

  # True (and the code is used up) on a match. A miss counts toward MAX_LOGIN_CODE_ATTEMPTS for this code
  # and MAX_LOGIN_CODE_FAILURES_PER_WINDOW for the family.
  def verify_login_code(code)
    return false unless login_code_pending? && !login_code_guesses_exhausted?

    if ActiveSupport::SecurityUtils.secure_compare(login_code_digest, login_code_digest_for(code.to_s.gsub(/\D/, "")))
      finish_email_login!
      true
    else
      update_columns(login_code_attempts: login_code_attempts + 1, login_code_failures_in_window: login_code_failures_in_window + 1)
      false
    end
  end

  # Uses up the pending code and link. Getting in by email proves control of the family's mailbox, so it
  # also clears the per-family email limits and any password lockout.
  def finish_email_login!
    update_columns(login_code_digest: nil, login_code_sent_at: nil, login_code_attempts: 0,
                   login_code_window_started_at: nil, login_codes_sent_in_window: 0, login_code_failures_in_window: 0,
                   failed_attempts: 0, locked_at: nil)
  end

  # Usernames are public, so anyone can lock a family's password sign-in on purpose. The lock therefore
  # only blocks passwords (Lockable#valid_for_authentication? refuses those itself); emailed codes and
  # links still sign a locked family in, and sessions already signed in (or remembered) stay signed in.
  def active_for_authentication?
    access_locked? || super
  end

  private

  def login_code_window_current?
    login_code_window_started_at.present? && login_code_window_started_at.after?(LOGIN_CODE_WINDOW.ago)
  end

  # Keyed per family, so the same code for two families never has the same digest.
  def login_code_digest_for(code)
    key = Rails.application.key_generator.generate_key("email login code")
    OpenSSL::HMAC.hexdigest("SHA256", key, "#{id}:#{code}")
  end

  def password_required?
    !persisted? || !password.nil? || !password_confirmation.nil?
  end
end
