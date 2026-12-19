# The Volunteers needed page: every upcoming or unscheduled event with a volunteer request that has an open spot,
# soonest first, with its requests and sign-up forms inline. Open to guests, like the events list.
class VolunteersController < ApplicationController
  def index
    @events = Event.open_for_volunteering.needing_volunteers
                   .includes(volunteer_requests: { volunteer_signups: { person: :family } })
                   .sort_by { |event| [ event.scheduled? ? 0 : 1, event.starts_at || event.created_at ] }

    return unless family_signed_in?

    # Who the forms offer: the family's active adults (any active adult, for admins). Only adults volunteer.
    adults = (current_family.admin? ? Person.active : current_family.people.active).adult.order(:last_name, :first_name).to_a
    @candidates_by_event = @events.to_h { |event| [ event.id, adults ] }
  end
end
