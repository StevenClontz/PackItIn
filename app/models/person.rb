class Person < ApplicationRecord
  belongs_to :family
  has_many :rsvps, dependent: :destroy
  has_many :volunteer_signups, dependent: :destroy
  has_many :leaderships, dependent: :destroy
  has_many :contact_for_events, class_name: "Event", foreign_key: :contact_id, inverse_of: :contact, dependent: :nullify

  enum :den, { adult: 0, lion: 1, tiger: 2, wolf: 3, bear: 4, webelos: 5, aol: 6, other_youth: 7 }, validate: true
  enum :gender, { male: 0, female: 1 }, validate: { allow_nil: true }

  # School grade: 0 is Kindergarten.
  GRADES = (0..12).freeze

  before_validation :normalize_contact_info

  # The one-click unsubscribe link in pack emails. It never expires, so links in old emails keep working.
  generates_token_for :unsubscribe

  # Former members, siblings and the like stay on file but are tucked away on most pages.
  scope :active, -> { where(active: true) }
  scope :inactive, -> { where(active: false) }
  # Youth in one of the actual Cub Scout dens (see .regular_dens).
  scope :den_scouts, -> { where(den: regular_dens) }
  # Active scouts in a den and active unit leaders: the people who keep a family active (see Family.active).
  scope :active_members, -> { active.merge(den_scouts.or(where(id: Leadership.select(:person_id)))) }

  # Active adults with an email address who haven't unsubscribed: who gets announcements and reminders.
  scope :notifiable, -> { active.where(den: :adult, email_opt_out: false).where.not(email: nil) }

  validates :first_name, :last_name, :den, presence: true
  validates :age, numericality: { only_integer: true, in: 0..120 }, allow_nil: true
  validates :grade, inclusion: { in: GRADES, message: "must be Kindergarten through 12th grade" }, allow_nil: true
  validate :leaders_stay_adults
  validates :email, uniqueness: { case_sensitive: false },
                     format: { with: URI::MailTo::EMAIL_REGEXP, message: "must be a valid email address" }, allow_blank: true
  validates :phone_number, uniqueness: true,
                            format: { with: /\A\d{10}\z/, message: "must be a 10-digit phone number" }, allow_blank: true

  # [[label, value], ...] for the den <select>.
  def self.den_options
    dens.keys.map { |den| [ I18n.t("people.dens.#{den}"), den ] }
  end

  # [[label, value], ...] for the gender <select>.
  def self.gender_options
    genders.keys.map { |gender| [ I18n.t("people.genders.#{gender}"), gender ] }
  end

  # [[label, value], ...] for the grade <select>.
  def self.grade_options
    GRADES.map { |grade| [ grade_label(grade), grade ] }
  end

  # "Kindergarten", "1st grade", ... "12th grade".
  def self.grade_label(grade)
    grade.zero? ? "Kindergarten" : "#{grade.ordinalize} grade"
  end

  # The actual Cub Scout dens, excluding the "adult" and "other_youth" catch-alls.
  def self.regular_dens
    dens.keys - %w[adult other_youth]
  end

  def self.normalize_phone_number(value)
    value.to_s.gsub(/\D/, "")
  end

  # The name used everywhere in the app: a nickname ("Tori") wins over the legal first name ("Victoria").
  def full_name
    "#{preferred_first_name} #{last_name}"
  end

  def preferred_first_name
    nickname.presence || first_name
  end

  # Every part of the legal name, e.g. "Dr Steven Craig Clontz Junior".
  def formal_name
    [ prefix, first_name, middle_name, last_name, suffix ].compact_blank.join(" ")
  end

  def grade_label
    self.class.grade_label(grade) if grade
  end

  def gender_label
    I18n.t("people.genders.#{gender}") if gender
  end

  def den_scout?
    self.class.regular_dens.include?(den)
  end

  def active_member?
    active? && (den_scout? || leaderships.any?)
  end

  def den_label
    I18n.t("people.dens.#{den}")
  end

  # The regular dens (excluding "other_youth") present among an adult's own family's people —
  # shown in parentheses on their den badge, e.g. "Adult (Lion/Bear)".
  def family_dens
    return [] unless adult? && family
    self.class.regular_dens & family.people.pluck(:den)
  end

  def notifiable?
    active? && adult? && email.present? && !email_opt_out?
  end

  def formatted_phone_number
    return nil if phone_number.blank?
    "(#{phone_number[0..2]}) #{phone_number[3..5]}-#{phone_number[6..9]}"
  end

  private

  # Leadership roles are for adults; moving a leader into a youth den would leave them orphaned.
  def leaders_stay_adults
    return if adult? || !den_changed? || leaderships.none?
    errors.add(:den, "can't be a youth den while this person holds a leadership role")
  end

  # Blank strings would collide on the unique index; punctuation in a phone number would not
  # match the normalized digits-only value used for login lookups (see Family#login).
  def normalize_contact_info
    self.email = email.presence
    self.phone_number = phone_number.present? ? self.class.normalize_phone_number(phone_number) : nil
  end
end
