require "test_helper"

class MassTransactionTest < ActiveSupport::TestCase
  def build(**attributes)
    MassTransaction.new({ direction: "charge", basis: "youth", rate_dollars: "200", counterparty: ledger_ref(funds(:general)),
                          recorded_on: Time.zone.today, admin: families(:admin) }.merge(attributes))
  end

  def count_for(batch, family)
    batch.eligible_lines.find { |line| line.family == family }&.count
  end

  test "counts per family, per active member and per active youth" do
    # The Example Family: Sam (an adult and cubmaster) and Lily (a Lion).
    assert_equal 1, count_for(build(basis: "family"), families(:one))
    assert_equal 2, count_for(build(basis: "member"), families(:one))
    assert_equal 1, count_for(build(basis: "youth"), families(:one))
  end

  test "inactive people, adults who aren't leaders and other youth aren't counted" do
    people(:smith_dad).leaderships.destroy_all
    families(:one).people.create!(first_name: "Max", last_name: "Smith", den: :other_youth)
    families(:one).people.create!(first_name: "Ava", last_name: "Smith", den: :wolf, active: false)

    assert_equal 1, count_for(build(basis: "member"), families(:one))
    assert_equal 1, count_for(build(basis: "youth"), families(:one))
  end

  test "inactive families and families with no one to count are left out" do
    lines = build(basis: "family").eligible_lines
    assert_not_includes lines.map(&:family), families(:admin)
    assert_equal Family.active.count, lines.size

    people(:smith_lion).update!(active: false)
    assert_nil count_for(build(basis: "youth"), families(:one)), "no active youth"
    assert_equal 1, count_for(build(basis: "member"), families(:one)), "still has an active leader"
  end

  test "a charge moves each chosen family's amount into the fund" do
    batch = build(memo: "Dues")
    assert batch.record(family_ids: [ families(:one).id, families(:three).id ]), batch.errors.full_messages.to_sentence

    assert_equal Money.new(-200_00), families(:one).balance
    assert_equal Money.new(-400_00), families(:three).balance, "two youth"
    assert_equal Money.new(0), families(:two).balance, "not chosen"
    assert_equal Money.new(600_00), funds(:general).balance
    assert_equal 2, batch.entries.size
    assert_equal [ "Dues (1 youth × $200.00)", "Dues (2 youth × $200.00)" ], batch.entries.map(&:memo).sort
    assert_equal families(:admin), batch.entries.first.recorded_by
  end

  test "a credit moves money from the account into each Scout Account" do
    batch = build(direction: "credit", basis: "family", rate_dollars: "15.50", counterparty: ledger_ref(events(:campout)))
    assert batch.record(family_ids: [ families(:one).id, families(:two).id ])

    assert_equal Money.new(15_50), families(:one).balance
    assert_equal Money.new(15_50), families(:two).balance
    assert_equal Money.new(-31_00), events(:campout).balance
    assert_equal [ "Mass credit" ], batch.entries.map(&:memo).uniq
  end

  test "a past date backdates every transfer" do
    batch = build(recorded_on: Date.new(2026, 9, 1))
    assert batch.record(family_ids: [ families(:one).id ])
    assert_equal Date.new(2026, 9, 1), batch.entries.first.recorded_at.to_date
  end

  test "families that aren't eligible are skipped, and at least one family is required" do
    batch = build
    assert batch.record(family_ids: [ families(:one).id, families(:admin).id ])
    assert_equal 1, batch.entries.size

    empty = build
    assert_no_difference [ "MassTransaction.count", "DoubleEntry::Line.count" ] do
      assert_not empty.record(family_ids: [])
    end
    assert_includes empty.errors.full_messages, "Choose at least one family"
  end

  test "rejects bad amounts, bases and accounts" do
    assert_not build(rate_dollars: "0").valid?
    assert_not build(rate_dollars: "abc").valid?
    assert_not build(rate_dollars: "").valid?
    assert_not build(basis: "adult").valid?
    assert_not build(direction: "sideways").valid?
    assert_not build(counterparty: ledger_ref(families(:two))).valid?
    assert_not build(counterparty: "outside").valid?

    funds(:campout).archive
    assert_not build(counterparty: ledger_ref(funds(:campout))).valid?

    make_recurring(events(:campout))
    assert_not build(counterparty: ledger_ref(events(:campout))).valid?
  end

  test "voiding the batch reverses every standing transfer" do
    batch = build
    assert batch.record(family_ids: [ families(:one).id, families(:two).id ])
    batch.entries.first.void(admin: families(:admin))

    assert batch.void(admin: families(:admin)), batch.errors.full_messages.to_sentence
    assert batch.voided?
    assert batch.entries.all?(&:voided?)
    assert_equal Money.new(0), families(:one).balance
    assert_equal Money.new(0), families(:two).balance
    assert_equal Money.new(0), funds(:general).balance

    assert_not batch.void(admin: families(:admin))
    assert_includes batch.errors.full_messages, "This batch has nothing left to void"
  end

  test "standing totals count only entries not voided" do
    batch = build
    assert batch.record(family_ids: [ families(:one).id, families(:three).id ])
    batch.entries.first.void(admin: families(:admin))

    count, total = MassTransaction.standing_totals([ batch ]).fetch(batch.id)
    assert_equal 1, count
    assert_includes [ Money.new(200_00), Money.new(400_00) ], total
  end
end
