# frozen_string_literal: true

class Ability
  include CanCan::Ability

  def initialize(family)
    # Events, their RSVP options and their volunteer requests are public information, visible even to guests.
    can :read, Event
    can :read, RsvpOption
    can :read, VolunteerRequest
    can :read, EventSeries

    # Guests (no signed-in family) have no further abilities.
    return unless family.present?

    if family.admin?
      can :manage, :all
      # Families are never deleted: one with no active scout or leader is simply inactive.
      cannot :destroy, Family
      # Archived funds are read-only until unarchived; only a fund with a $0 balance can be archived.
      # Funds are never deleted, only archived.
      cannot :destroy, Fund
      cannot %i[update archive], Fund, &:archived?
      cannot(:archive, Fund) { |fund| !fund.balance.zero? }
      cannot(:unarchive, Fund) { |fund| !fund.archived? }
      # The Online Payments fund is used by the app (see Fund.online_payments).
      cannot :archive, Fund, &:system?
      # A reimbursed receipt is tied to its ledger transfer: it can't be changed, deleted or have its status changed
      # until that is voided.
      cannot(%i[update destroy accept decline reopen], Receipt) { |receipt| !receipt.editable? }
    else
      # Not :manage: with an `id` condition CanCan would build `Family.new(id: family.id)`
      # for :new, which would then pass the check.
      can :read, Family, id: family.id
      can :update, Family, id: family.id

      # A family's own Scout Account is private to it. Fund and Event Account ledgers are
      # admin-only for now, pending a future pack-wide transparency dashboard.
      can :view_account, Family, id: family.id
      # Paying through Stripe into its own Scout Account (OnlinePaymentsController).
      can :reload, Family, id: family.id
      can :show, OnlinePayment, family_id: family.id

      # People are only visible to their own family, and only admins can change them.
      can :read, Person, family_id: family.id
      can :update_notifications, Person, family_id: family.id

      # Families RSVP their own people once the event is scheduled and marked RSVP-ready, and until its RSVP
      # deadline passes (a block: the deadline falls back to ends_at, which a hash condition can't express).
      can :pay, Event # its own RSVPs' costs, from its own Scout Account (EventPaymentsController)
      can :read, Rsvp, person: { family_id: family.id }
      # Once the family has paid toward the event, its RSVPs are locked (an admin can still change them).
      can %i[create update], Rsvp do |rsvp|
        rsvp.person&.family_id == family.id && rsvp.event&.rsvp_open? &&
          !EventPayment.new(event: rsvp.event, family: family).paid?
      end

      # Families volunteer their own people for an event's requests (and edit their notes or withdraw)
      # until the event ends.
      can %i[create update destroy], VolunteerSignup do |signup|
        signup.person&.family_id == family.id && signup.event&.volunteering_open?
      end

      # Families submit receipts to be paid back (and see them on their family page; the receipts index is
      # admins' review queue), and can change or withdraw them until an admin decides.
      can %i[show create], Receipt, family_id: family.id
      can %i[update destroy], Receipt, family_id: family.id, status: "pending"
      can :file, Receipt, family_id: family.id
    end
  end
end
