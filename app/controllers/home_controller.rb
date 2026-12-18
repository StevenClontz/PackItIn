class HomeController < ApplicationController
  UPCOMING_EVENTS = 5
  RECENT_ACTIVITY = 5

  def index
    @upcoming_events = Event.upcoming.limit(UPCOMING_EVENTS)
    @unscheduled_events = Event.unscheduled
    @recent_lines = current_family.ledger_lines.limit(RECENT_ACTIVITY).to_a if family_signed_in?
  end
end
