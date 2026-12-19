# Every date of a recurring event (see EventSeries), public like the events themselves.
class EventSeriesController < ApplicationController
  load_and_authorize_resource

  def show
    events = @event_series.events
    @upcoming = events.upcoming.to_a
    @past = events.past.to_a
  end
end
