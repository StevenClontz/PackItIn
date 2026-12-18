# frozen_string_literal: true

class Ability
  include CanCan::Ability

  def initialize(family)
    # Events, their RSVP options and their volunteer requests are public information, visible even to guests.
    can :read, Event
    can :read, RsvpOption
    can :read, VolunteerRequest

    # Guests (no signed-in family) have no further abilities.
    return unless family.present?

    if family.admin?
      can :manage, :all
      cannot :destroy, Family, id: family.id
      # Archived funds are read-only until unarchived; only a fund with a $0 balance can be archived.
      cannot %i[update destroy archive], Fund, &:archived?
      cannot(:archive, Fund) { |fund| !fund.balance.zero? }
      cannot(:unarchive, Fund) { |fund| !fund.archived? }
    else
      # Not :manage: with an `id` condition CanCan would build `Family.new(id: family.id)`
      # for :new, which would then pass the check.
      can :read, Family, id: family.id
      can :update, Family, id: family.id

      # A family's own Scout Account is private to it. Fund and Event Account ledgers are
      # admin-only for now, pending a future pack-wide transparency dashboard.
      can :view_account, Family, id: family.id

      # People are only visible to their own family, and only admins can change them.
      can :read, Person, family_id: family.id
      can :update_notifications, Person, family_id: family.id

      # Families RSVP their own people once the event is scheduled and marked RSVP-ready, and until its RSVP
      # deadline passes (a block: the deadline falls back to ends_at, which a hash condition can't express).
      can :pay, Event # its own RSVPs' costs, from its own Scout Account (EventPaymentsController)
      can :read, Rsvp, person: { family_id: family.id }
      can %i[create update], Rsvp do |rsvp|
        rsvp.person&.family_id == family.id && rsvp.event&.rsvp_open?
      end

      # Families volunteer their own people for an event's requests (and edit their notes or withdraw)
      # until the event ends.
      can %i[create update destroy], VolunteerSignup do |signup|
        signup.person&.family_id == family.id && signup.event&.volunteering_open?
      end
    end
  end
end
