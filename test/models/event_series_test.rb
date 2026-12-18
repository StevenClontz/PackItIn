require "test_helper"

class EventSeriesTest < ActiveSupport::TestCase
  setup do
    @year = ProgramYear.find_or_create_by!(start_year: 2026)
  end

  # A Monday 6:30-8 PM meeting starting Oct 5, 2026.
  def build_meeting(**attrs)
    Event.new({ title: "Den Meeting", program_year: @year, starts_at: Time.zone.local(2026, 10, 5, 18, 30),
                ends_at: Time.zone.local(2026, 10, 5, 20), contact: people(:smith_dad), adults_only: true,
                rsvp_ready: true, rsvp_deadline_at: Time.zone.local(2026, 10, 4, 12) }.merge(attrs))
  end

  def generate(event = build_meeting, interval_weeks: 1, until_on: Date.new(2026, 11, 9))
    EventSeries.generate!(event, interval_weeks: interval_weeks, until_on: until_on)
  end

  test "weekly events through the until date, keeping the wall-clock time across daylight saving" do
    series = generate
    starts = series.events.map(&:starts_at)
    assert_equal [ 5, 12, 19, 26 ].map { |day| Time.zone.local(2026, 10, day, 18, 30) } +
                 [ 2, 9 ].map { |day| Time.zone.local(2026, 11, day, 18, 30) }, starts
    assert(series.events.all? { |event| event.ends_at == event.starts_at + 90.minutes })
    assert_equal "Every week until Nov 9, 2026", series.summary
  end

  test "every 2 weeks stops before passing the until date" do
    series = generate(interval_weeks: 2, until_on: Date.new(2026, 11, 15))
    assert_equal [ Date.new(2026, 10, 5), Date.new(2026, 10, 19), Date.new(2026, 11, 2) ], series.events.map { |event| event.starts_at.to_date }
    assert_equal "Every 2 weeks until Nov 15, 2026", series.summary
  end

  test "copies carry the settings and shift the RSVP deadline, but start fresh" do
    first = build_meeting
    first.announced_at = Time.current
    series = generate(first)
    copy = series.events.second

    assert_equal [ "Den Meeting", people(:smith_dad), true, true, @year ], [ copy.title, copy.contact, copy.adults_only, copy.rsvp_ready, copy.program_year ]
    assert_equal Time.zone.local(2026, 10, 11, 12), copy.rsvp_deadline_at
    assert_nil copy.announced_at
  end

  test "generation is all or nothing" do
    event = build_meeting(contact: people(:smith_lion)) # a youth can't be the contact
    assert_no_difference [ "Event.count", "EventSeries.count" ] do
      assert_raises(ActiveRecord::RecordInvalid) { generate(event) }
    end
  end

  test "copying ways to attend and volunteer requests to later events skips names they already have" do
    series = generate(until_on: Date.new(2026, 10, 19))
    first, second, third = series.events.to_a
    first.rsvp_options.create!(name: "Pizza dinner")
    first.rsvp_options.find_by!(name: "Pizza dinner").update_column(:cost_cents, 500) # priced before the no-costs rule
    request = first.volunteer_requests.create!(name: "Snacks", slots: 2)
    request.volunteer_signups.create!(person: people(:smith_dad))
    second.rsvp_options.create!(name: "PIZZA DINNER")

    assert_equal 2, series.copy_extras_from!(first)
    assert_equal [ "PIZZA DINNER" ], second.rsvp_options.pluck(:name)
    assert_equal [ "Snacks" ], second.volunteer_requests.pluck(:name)
    assert_nil third.rsvp_options.find_by!(name: "Pizza dinner").cost_cents, "costs aren't copied"
    copied = third.volunteer_requests.find_by!(name: "Snacks")
    assert_equal 2, copied.slots
    assert_empty copied.volunteer_signups, "sign-ups aren't copied"
    assert_equal 0, series.copy_extras_from!(third), "nothing after the last event"
  end
end
