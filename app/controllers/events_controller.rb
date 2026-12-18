class EventsController < ApplicationController
  before_action :authenticate_family!, except: %i[index show]
  load_and_authorize_resource

  def index
    @upcoming = @events.upcoming
    @unscheduled = @events.unscheduled
    # Past events from this program year are listed; earlier ones are grouped by program year ("2024-2025"),
    # newest first. (Looked up by start year, so viewing the page never creates a ProgramYear.)
    this_year = ProgramYear.start_year_for(Time.current)
    past = @events.past.joins(:program_year).includes(:program_year)
    @past = past.where(program_years: { start_year: this_year.. })
    @earlier_years = past.where(program_years: { start_year: ...this_year })
                         .group_by(&:program_year).sort_by { |year, _events| -year.start_year }
  end

  def show
    @options = @event.rsvp_options.to_a
    @volunteer_requests = @event.volunteer_requests.includes(volunteer_signups: { person: :family }).to_a

    if family_signed_in?
      # Inactive people only appear once they have an RSVP (from before they became inactive).
      responded = @event.rsvps.select(:person_id)
      @people = @event.eligible_people(current_family.people.where(active: true).or(current_family.people.where(id: responded))).order(:last_name, :first_name)
      @rsvps = @event.rsvps.where(person: @people).includes(:rsvp_option).index_by(&:person_id)
      @payment = EventPayment.new(event: @event, family: current_family)
      # Who can be picked in the volunteer forms: a family's own active people; anyone active, for admins.
      @volunteer_candidates = @event.eligible_people(current_family.admin? ? Person.active : current_family.people.active).order(:last_name, :first_name).to_a

      if current_family.admin?
        @everyone = @event.eligible_people(Person.active.or(Person.where(id: responded))).includes(:family).order(:last_name, :first_name)
        @responses = @event.rsvps.includes(:rsvp_option).index_by(&:person_id)
      end
    end
  end

  def new
    @event.program_year ||= ProgramYear.current
  end

  def create
    if @event.save
      redirect_to @event, notice: "Event created."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @event.update(event_params)
      redirect_to @event, notice: "Event updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    if @event.destroy
      redirect_to events_path, notice: "Event deleted.", status: :see_other
    else
      redirect_to @event, alert: @event.errors.full_messages.to_sentence, status: :see_other
    end
  end

  private

  def event_params
    params.expect(event: %i[title description starts_at ends_at packing_list_url contact_id rsvp_ready rsvp_deadline_at adults_only program_year_id])
  end
end
