module PeopleHelper
  # How far ahead a registration or SYT expiry gets flagged as due.
  RENEWAL_WINDOW = 30.days

  PILL_CLASSES = "rounded-full px-2 py-0.5 text-xs font-medium".freeze
  GRAY = "bg-gray-100 text-gray-700".freeze

  # The pills shown next to a person's name: their den (Adult, Lion, ... AOL, Other Youth), then
  # Unregistered, Inactive, and Registration/SYT renewal pills when they apply. An adult's den pill
  # also gets their family's regular dens appended, e.g. "(Lion)" or "(Tiger/Wolf)" (see Person#family_dens).
  # Only admins see the status pills; everyone else sees just the den.
  def person_badges(person)
    den = pill(den_pill_text(person), GRAY, "badge-den")
    return den unless family_signed_in? && current_family.admin?

    pills = [ den ]
    pills << pill(I18n.t("people.unregistered"), GRAY, "badge-unregistered") if person.scouting_america_id.blank?
    pills << pill(I18n.t("people.inactive"), GRAY, "badge-inactive") unless person.active?
    pills << expiry_badge(person.registration_expires_on, "Registration")
    pills << expiry_badge(person.syt_expires_on, "SYT")
    safe_join(pills.compact, " ")
  end

  # A Scouting America date, "—" when unknown. An expiry date that has passed is red.
  def roster_date(date, expiry: false)
    return "—" if date.nil?

    text = roster_day(date)
    expiry && date.past? ? tag.span("#{text} (expired)", class: "expired text-red-600") : text
  end

  # "January 1, 2020"
  def roster_day(date)
    date.strftime("%B %-d, %Y")
  end

  private

  def den_pill_text(person)
    return person.den_label if person.family_dens.empty?

    "#{person.den_label} (#{person.family_dens.map { |den| I18n.t("people.dens.#{den}") }.join('/')})"
  end

  # Amber when the date falls within RENEWAL_WINDOW, red once it has passed, nothing otherwise.
  def expiry_badge(date, label)
    return if date.nil? || date > Date.current + RENEWAL_WINDOW

    if date < Date.current
      pill(I18n.t("people.renewal_expired", label:), "bg-red-100 text-red-700", "badge-expired", title: roster_day(date))
    else
      pill(I18n.t("people.renewal_due", label:, date: date.strftime("%b %-d")), "bg-amber-100 text-amber-800", "badge-renewal", title: roster_day(date))
    end
  end

  def pill(text, colors, hook, **options)
    tag.span(text, class: "#{hook} #{PILL_CLASSES} #{colors}", **options)
  end
end
