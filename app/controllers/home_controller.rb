class HomeController < ApplicationController
  FEATURED_EVENTS = 5 # cards
  ONE_LINE_WINDOW = 4.weeks # how far ahead other events are listed, one line each
  RECENT_ACTIVITY = 5

  def index
    # The next few featured events, and everything else coming up soon, in date order.
    featured = Event.upcoming.featured.limit(FEATURED_EVENTS).to_a
    others = Event.upcoming.not_featured.where(starts_at: ..ONE_LINE_WINDOW.from_now).to_a
    @upcoming_events = (featured + others).sort_by(&:starts_at)
    @unscheduled_events = Event.unscheduled
    @recent_lines = current_family.ledger_lines.limit(RECENT_ACTIVITY).to_a if family_signed_in?
  end
end
