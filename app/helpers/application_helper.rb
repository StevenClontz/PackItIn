module ApplicationHelper
  # The menu's Volunteers badge: upcoming events in the next month that still need volunteers. Memoized, since
  # the menu renders twice (desktop and mobile).
  def volunteer_needs_count
    @volunteer_needs_count ||= Event.needing_volunteers_soon_count
  end

  # The volunteer-needs modal: the soonest few of the events the badge counts.
  def nearest_volunteer_needs(limit = 3)
    @nearest_volunteer_needs ||= Event.needing_volunteers_soon.includes(volunteer_requests: :volunteer_signups).limit(limit).to_a
  end

  # The menu's Receipts badge for admins: receipts waiting for review. Memoized like volunteer_needs_count.
  def pending_receipts_count
    @pending_receipts_count ||= Receipt.pending.count
  end

  # A Money amount, e.g. $12.50, with negatives (money owed) in red.
  def money(amount)
    # Money formats a negative as "$-5.00"; write it the usual way, "-$5.00".
    text = "#{'-' if amount.negative?}#{amount.abs.format}"
    tag.span(text, class: ("text-red-600" if amount.negative?))
  end

  def format_ledger_time(time)
    time.strftime("%b %-d, %Y %-I:%M %p %Z")
  end

  # Admin-written markdown as sanitized HTML. Raw HTML in the source is dropped, not rendered.
  def markdown(text)
    html = Commonmarker.to_html(text.to_s.encode(Encoding::UTF_8), options: {
      extension: { strikethrough: true, table: true, autolink: true, tasklist: true },
      render: { unsafe: false }
    })
    sanitize(html)
  end

  # The app's display name, e.g. in the nav and page title. Override per deployment with APP_NAME.
  def app_name
    ENV.fetch("APP_NAME", "Pack It In")
  end
end
