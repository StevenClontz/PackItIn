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
end
