module EmailLoginsHelper
  # Options for the sign-in page's family select: active families, then inactive ones in an optgroup
  # (a <select> can't tuck them away in <details>).
  def email_login_family_options
    active, inactive = Family.partition_by_active(Family.email_login_eligible.order(:name))
    options = options_for_select(active.map { |family| [ family.name, family.id ] })
    return options if inactive.empty?

    options + tag.optgroup(options_for_select(inactive.map { |family| [ family.name, family.id ] }), label: "Inactive families")
  end

  # "s**@example.com": enough to tell which inbox to check, without showing the address to anyone
  # who picks the family on the sign-in page.
  def masked_email(email)
    local, domain = email.to_s.split("@", 2)
    "#{local[0]}#{'*' * [ local.length - 1, 2 ].max}@#{domain}"
  end
end
