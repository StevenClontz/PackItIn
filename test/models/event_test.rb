require "test_helper"

class EventTest < ActiveSupport::TestCase
  def build_event(**attrs)
    attrs = { title: "Cookout", starts_at: 1.day.from_now, ends_at: 1.day.from_now + 2.hours, rsvp_ready: true }.merge(attrs)
    Event.new({ program_year: program_year_for(attrs[:starts_at]) }.merge(attrs))
  end

  test "valid with a title and start and end times" do
    assert build_event.valid?
  end

  test "description and rsvp deadline are optional" do
    event = build_event(description: nil, rsvp_deadline_at: nil)
    assert event.valid?
  end

  test "requires a title" do
    event = build_event(title: nil)
    assert_not event.valid?
    assert_includes event.errors[:title], "can't be blank"
  end

  test "start and end times are both set, or both blank for an unscheduled event" do
    [ { starts_at: nil }, { ends_at: nil } ].each do |blank|
      event = build_event(**blank)
      assert_not event.valid?, blank.inspect
      assert_includes event.errors[:base], "Start time and end time must both be set, or both left blank to leave the event unscheduled"
    end

    event = build_event(starts_at: nil, ends_at: nil, rsvp_ready: false)
    assert event.valid?
    assert_not event.scheduled?
  end

  test "an unscheduled event can't open RSVPs" do
    event = build_event(starts_at: nil, ends_at: nil, rsvp_ready: true)
    assert_not event.valid?
    assert_includes event.errors[:rsvp_ready], "can't be checked until the event is scheduled"
  end

  test "an event with RSVPs can't lose its date" do
    event = events(:pack_meeting)
    event.assign_attributes(starts_at: nil, ends_at: nil, rsvp_ready: false)
    assert_not event.valid?
    assert_includes event.errors[:base], "Start and end times can't be cleared once people have RSVPed"

    event = events(:campout)
    event.assign_attributes(starts_at: nil, ends_at: nil, rsvp_ready: false)
    assert event.valid?, "no RSVPs yet"
  end

  test "an unscheduled event takes no RSVPs but takes volunteers" do
    event = events(:unscheduled_campout)
    assert_not event.scheduled?
    assert_nil event.rsvp_closes_at
    assert_not event.rsvp_open?
    assert_not event.rsvp_closed?
    assert event.volunteering_open?
  end

  test "unscheduled events are neither upcoming nor past, and are listed oldest first" do
    newer = Event.create!(title: "Blue and Gold", program_year: program_year_for(nil), created_at: 1.minute.from_now)
    assert_equal [ events(:unscheduled_campout), newer ], Event.unscheduled.to_a
    assert_not_includes Event.upcoming, newer
    assert_not_includes Event.past, newer
  end

  test "must end after it starts" do
    start = 1.day.from_now
    [ start, start - 1.hour ].each do |finish|
      event = build_event(starts_at: start, ends_at: finish)
      assert_not event.valid?
      assert_includes event.errors[:ends_at], "must be after the start time"
    end
  end

  test "times use Central Time" do
    assert_equal "Central Time (US & Canada)", Time.zone.name
    event = build_event(starts_at: "2026-10-03T18:00", ends_at: "2026-10-03T19:30")
    assert_equal Time.utc(2026, 10, 3, 23, 0), event.starts_at.utc # CDT is UTC-5
  end

  test "fixture times are relative to now, in Central Time" do
    assert_equal 18, events(:pack_meeting).starts_at.hour
    assert events(:pack_meeting).starts_at.future?
    assert events(:past_hike).ends_at.past?
  end

  test "rsvp_closes_at defaults to the end time and honors an explicit deadline" do
    event = build_event
    assert_equal event.ends_at, event.rsvp_closes_at

    deadline = event.starts_at - 1.day
    event.rsvp_deadline_at = deadline
    assert_equal deadline, event.rsvp_closes_at
  end

  test "rsvps are open until the deadline" do
    event = build_event(starts_at: Time.zone.local(2026, 10, 3, 18), ends_at: Time.zone.local(2026, 10, 3, 19))

    travel_to Time.zone.local(2026, 10, 3, 18, 59) do
      assert event.rsvp_open?
    end
    travel_to Time.zone.local(2026, 10, 3, 19, 1) do
      assert_not event.rsvp_open?
    end

    event.rsvp_deadline_at = Time.zone.local(2026, 10, 1, 12)
    travel_to Time.zone.local(2026, 10, 1, 11, 59) do
      assert event.rsvp_open?
    end
    travel_to Time.zone.local(2026, 10, 1, 12, 1) do
      assert_not event.rsvp_open?
    end
  end

  test "new events aren't ready for RSVPs, and aren't open until they are" do
    event = build_event(rsvp_ready: false)
    assert_not Event.new.rsvp_ready?
    assert_not event.rsvp_open?
    assert_not event.rsvp_closed?, "not open yet isn't closed"

    event.rsvp_ready = true
    assert event.rsvp_open?
  end

  test "rsvps are closed once a ready event's deadline passes" do
    event = build_event(rsvp_deadline_at: 1.hour.ago)
    assert event.rsvp_closed?
    assert_not event.rsvp_open?
  end

  test "the contact must be an adult" do
    assert build_event(contact: people(:smith_dad)).valid?

    event = build_event(contact: people(:smith_lion))
    assert_not event.valid?
    assert_includes event.errors[:contact], "must be an adult"
  end

  test "deleting the contact leaves the event without one" do
    event = build_event(contact: people(:jones_dad))
    event.save!
    people(:jones_dad).destroy!
    assert_nil event.reload.contact
  end

  test "the packing list must be a web address; blank means none" do
    assert build_event(packing_list_url: "https://docs.example.com/list").valid?
    assert_nil build_event(packing_list_url: "  ").packing_list_url
    assert_not build_event(packing_list_url: "javascript:alert(1)").valid?
    assert_not build_event(packing_list_url: "packing list").valid?
  end

  test "upcoming and past scopes split on the end time" do
    assert_includes Event.upcoming, events(:pack_meeting)
    assert_includes Event.upcoming, events(:campout)
    assert_not_includes Event.upcoming, events(:past_hike)
    assert_equal [ events(:past_hike) ], Event.past.to_a

    assert_equal [ events(:pack_meeting), events(:setup_meeting), events(:campout), events(:weekend_trip) ], Event.upcoming.to_a, "soonest first"
  end

  test "an event in progress is still upcoming" do
    event = build_event(title: "Now", starts_at: 1.hour.ago, ends_at: 1.hour.from_now)
    event.save!
    assert_includes Event.upcoming, event
    assert_not_includes Event.past, event
  end

  test "destroying an event destroys its rsvps" do
    assert_difference "Rsvp.count", -3 do
      events(:pack_meeting).destroy!
    end
  end

  # --- account ---

  test "an event has its own account, starting at zero" do
    assert_equal Money.new(0), events(:campout).balance
    assert_not events(:campout).ledger_activity?
    assert_equal "Event Account", events(:campout).ledger_account_label
  end

  test "an event's balance follows the ledger" do
    transact from: :outside, to: events(:campout), dollars: 40
    transact from: families(:one), to: events(:campout), dollars: 10
    assert_equal Money.new(50_00), events(:campout).balance
    assert_equal Money.new(40_00), Ledger.total_held, "the transfer from a family doesn't change what the pack holds"
  end

  test "an event with account activity can't be destroyed" do
    transact from: :outside, to: events(:campout), dollars: 5

    assert_no_difference [ "Event.count", "Rsvp.count" ] do
      assert_not events(:campout).destroy
    end
    assert_includes events(:campout).errors.full_messages, "Fall Campout has Event Account activity and can't be deleted"
  end

  test "an event without activity can still be destroyed" do
    assert_difference "Event.count", -1 do
      assert events(:campout).destroy
    end
  end

  test "attaches uploaded files linked from the description, once each" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("flyer"), filename: "flyer.pdf", content_type: "application/pdf")
    url = "/rails/active_storage/blobs/redirect/#{blob.signed_id}/flyer.pdf"
    event = build_event(description: "See [the flyer](#{url}).")

    event.save!
    assert_equal [ blob ], event.description_files.blobs.to_a

    event.update!(description: "Updated. [Flyer](#{url}), again [here](#{url}).")
    assert_equal [ blob ], event.reload.description_files.blobs.to_a
  end

  test "ignores blob links with invalid signed ids" do
    event = build_event(description: "![x](/rails/active_storage/blobs/redirect/bogus/x.png)")
    event.save!
    assert_not event.description_files.attached?
  end

  test "requires a program year" do
    event = build_event(program_year: nil)
    assert_not event.valid?
    assert_includes event.errors[:program_year], "must exist"
  end

  test "a scheduled event must start within its program year" do
    year = ProgramYear.find_or_create_by!(start_year: 2026)
    assert build_event(program_year: year, starts_at: Time.zone.local(2026, 8, 1, 9), ends_at: Time.zone.local(2026, 8, 1, 12)).valid?
    assert build_event(program_year: year, starts_at: Time.zone.local(2027, 7, 31, 9), ends_at: Time.zone.local(2027, 7, 31, 12)).valid?

    event = build_event(program_year: year, starts_at: Time.zone.local(2026, 7, 31, 9), ends_at: Time.zone.local(2026, 7, 31, 12))
    assert_not event.valid?
    assert_includes event.errors[:starts_at], "must fall within the 2026-2027 program year (Aug 1, 2026 to Jul 31, 2027)"
  end

  test "an unscheduled event can sit in any program year" do
    year = ProgramYear.find_or_create_by!(start_year: 2030)
    assert build_event(program_year: year, starts_at: nil, ends_at: nil, rsvp_ready: false).valid?
  end

  # --- recurring ---

  def repeating_event(**attrs)
    year = ProgramYear.find_or_create_by!(start_year: 2026)
    Event.new({ title: "Den Meeting", program_year: year, starts_at: Time.zone.local(2026, 10, 5, 18, 30),
                ends_at: Time.zone.local(2026, 10, 5, 20), repeat_every_weeks: 1 }.merge(attrs))
  end

  test "a repeating event needs a start time and an until date within its program year" do
    event = repeating_event(starts_at: nil, ends_at: nil)
    assert_not event.save_with_repeats
    assert_includes event.errors[:base], "An event needs a start time to repeat"

    event = repeating_event(repeat_until: Date.new(2026, 10, 1))
    assert_not event.save_with_repeats
    assert_includes event.errors[:repeat_until], "must be on or after the start date"

    event = repeating_event(repeat_until: Date.new(2027, 8, 1))
    assert_not event.save_with_repeats
    assert_includes event.errors[:repeat_until], "must be within the 2026-2027 program year (Aug 1, 2026 to Jul 31, 2027)"

    event = repeating_event(repeat_every_weeks: 5)
    assert_not event.save_with_repeats
    assert_includes event.errors[:repeat_every_weeks], "must be every 1 to 4 weeks"
    assert_equal 0, EventSeries.count
  end

  test "a blank until date repeats through July 31" do
    event = repeating_event(repeat_every_weeks: 4)
    assert event.save_with_repeats
    assert_equal Date.new(2027, 7, 31), event.event_series.until_on
    assert_equal Date.new(2027, 7, 12), event.event_series.events.last.starts_at.to_date, "every 4 weeks from Oct 5"
  end

  test "not repeating is a plain save" do
    event = repeating_event(repeat_every_weeks: nil)
    assert event.save_with_repeats
    assert_not event.in_series?
  end

  def weekly_series(until_on: Date.new(2026, 10, 26))
    event = repeating_event(repeat_until: until_on, rsvp_deadline_at: Time.zone.local(2026, 10, 4, 12))
    assert event.save_with_repeats
    event.event_series.events.to_a
  end

  test "changes to this and later events skip earlier ones and carry a time move forward" do
    first, second, third, fourth = weekly_series
    # Move from Monday 6:30 PM to Tuesday 7 PM.
    updated = second.update_with_later_events(title: "Den Night", starts_at: Time.zone.local(2026, 10, 13, 19), ends_at: Time.zone.local(2026, 10, 13, 20, 30))
    assert_equal 2, updated

    assert_equal "Den Meeting", first.reload.title
    assert_equal Time.zone.local(2026, 10, 5, 18, 30), first.starts_at
    [ third, fourth ].each(&:reload)
    assert_equal [ "Den Night", "Den Night" ], [ third.title, fourth.title ]
    assert_equal [ Time.zone.local(2026, 10, 20, 19), Time.zone.local(2026, 10, 27, 19) ], [ third.starts_at, fourth.starts_at ]
    assert_equal Time.zone.local(2026, 10, 27, 20, 30), fourth.ends_at
    # Second's deadline (Sun noon) didn't move with its start, so later deadlines keep that same lead time.
    assert_equal Time.zone.local(2026, 10, 25, 12), fourth.rsvp_deadline_at
  end

  test "a location is optional and its map link must be a Google Maps link" do
    event = build_event(location: "  ", maps_link: "  ")
    assert event.valid?
    assert_nil event.location
    assert_nil event.maps_link

    [ "https://maps.app.goo.gl/abc123", "https://www.google.com/maps/place/Zilker+Park", "https://goo.gl/maps/xyz",
      "https://maps.google.com/?q=Zilker", "https://google.com/maps?q=park" ].each do |url|
      assert build_event(maps_link: url).valid?, url
    end
    [ "https://example.com/maps", "https://www.google.com/search?q=park", "javascript:alert(1)", "Zilker Park",
      "https://maps.app.goo.gl/a b", "https://evil.com/?maps.app.goo.gl" ].each do |url|
      event = build_event(maps_link: url)
      assert_not event.valid?, url
      assert_includes event.errors[:maps_link], "must be a Google Maps link"
    end
    assert_not build_event(location: "x" * 201).valid?
  end

  test "a series edit carries the location and map link to later events" do
    _first, second, third = weekly_series
    second.update_with_later_events(location: "Zilker Park", maps_link: "https://maps.app.goo.gl/abc123")
    assert_equal [ "Zilker Park", "https://maps.app.goo.gl/abc123" ], [ third.reload.location, third.maps_link ]
  end

  test "only changed attributes carry forward, so later events keep their own edits" do
    _first, second, third = weekly_series
    third.update!(packing_list_url: "https://example.com/third")
    second.update_with_later_events(title: "Den Night")
    assert_equal "https://example.com/third", third.reload.packing_list_url
    assert_equal "Den Night", third.title
  end

  test "changing this and later events is all or nothing" do
    _first, second, third, fourth = weekly_series(until_on: Date.new(2027, 7, 26))
    last = second.event_series.events.last
    # Moving every later date a week on pushes the last one past July 31.
    assert_not second.update_with_later_events(starts_at: second.starts_at + 1.week, ends_at: second.ends_at + 1.week)
    assert_match(/Aug 2 event: Starts at must fall within the 2026-2027 program year/, second.errors.full_messages.to_sentence)
    assert_equal Time.zone.local(2026, 10, 12, 18, 30), second.reload.starts_at
    assert_equal Time.zone.local(2026, 10, 19, 18, 30), third.reload.starts_at
    assert_equal last.starts_at, last.reload.starts_at
    assert fourth
  end

  test "deleting this and later events, all or nothing, and the series goes when it's empty" do
    first, second, third, fourth = weekly_series
    # Money moved before recurring events lost their accounts: record it while out of the series, then put it back.
    series_id = fourth.event_series_id
    Event.where(id: fourth.id).update_all(event_series_id: nil)
    transact(from: :outside, to: fourth.reload, dollars: 10)
    Event.where(id: fourth.id).update_all(event_series_id: series_id)
    assert_no_difference "Event.count" do
      assert_not second.destroy_with_later_events
    end
    assert_match "has Event Account activity", second.errors.full_messages.to_sentence

    assert Event.exists?(third.id)

    Event.where(id: fourth.id).update_all(event_series_id: nil) # take the one with money out of the series
    # A fresh copy: Rails doesn't fully reset a record whose destroy was rolled back (as a new request would load it).
    assert_equal 2, Event.find(second.id).destroy_with_later_events
    assert_equal [ first ], first.event_series.events.reload.to_a

    assert_difference "EventSeries.count", -1 do
      first.destroy!
    end
  end

  # --- volunteers needed ---

  test "events needing volunteers, and the badge count for the next month" do
    assert_equal [ events(:weekend_trip) ], Event.needing_volunteers.to_a
    assert_equal 0, Event.needing_volunteers_soon_count, "the weekend trip is five weeks out"
    assert_equal 1, Event.needing_volunteers_soon_count(6.weeks)

    events(:pack_meeting).volunteer_requests.create!(name: "Greeters")
    events(:past_hike).volunteer_requests.create!(name: "Trail sweep")
    events(:unscheduled_campout).volunteer_requests.create!(name: "Find a campsite")
    assert_equal 1, Event.needing_volunteers_soon_count, "not past or unscheduled events"
    assert_equal [ events(:pack_meeting) ], Event.needing_volunteers_soon.to_a
    assert_equal [ events(:pack_meeting), events(:weekend_trip), events(:unscheduled_campout) ].sort_by(&:id),
                 Event.open_for_volunteering.needing_volunteers.order(:id).to_a
  end

  # --- Event Accounts: recurring events have none ---

  test "a one-off event has an Event Account, a recurring one doesn't" do
    assert events(:campout).event_account?
    assert_not make_recurring(events(:campout)).event_account?
  end

  test "a recurring event that moved money before keeps its Event Account" do
    transact from: :outside, to: events(:campout), dollars: 10
    assert make_recurring(events(:campout)).event_account?
  end
end
