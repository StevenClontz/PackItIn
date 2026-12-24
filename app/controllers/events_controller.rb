class EventsController < ApplicationController
  before_action :authenticate_family!, except: %i[index show embed]
  load_and_authorize_resource except: :embed
  # The embed may be framed by sites on the pack's domain (see #embed_frame_ancestors), not only by this one.
  content_security_policy(only: :embed) { |policy| policy.frame_ancestors(*embed_frame_ancestors) }

  def index
    load_listing
  end

  # The events list without the site's navigation, scripts or admin controls, for an <iframe> on another site.
  def embed
    authorize! :read, Event
    @events = Event.accessible_by(current_ability)
    load_listing
    # X-Frame-Options can't name a domain's subdomains; the CSP's frame-ancestors decides instead.
    response.headers.delete("X-Frame-Options")
    render layout: "embed"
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
      # Who can be picked in the volunteer forms: a family's own active adults; any active adult, for admins.
      @volunteer_candidates = (current_family.admin? ? Person.active : current_family.people.active).adult.order(:last_name, :first_name).to_a

      if current_family.admin?
        @everyone = @event.eligible_people(Person.active.or(Person.where(id: responded))).includes(:family).order(:last_name, :first_name)
        @responses = @event.rsvps.includes(:rsvp_option).index_by(&:person_id)
      end
    end
  end

  def new
    # Not saved until the event is (HasProgramYear), so opening the form never creates a ProgramYear.
    @event.program_year ||= ProgramYear.find_or_initialize_by(start_year: ProgramYear.start_year_for(Time.current))
  end

  def create
    if @event.save_with_repeats
      notice = if @event.in_series?
        "#{helpers.pluralize(@event.event_series.events.count, 'event')} created, #{@event.event_series.summary.downcase_first}."
      else
        "Event created."
      end
      redirect_to @event, notice: notice
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  # With apply_to=later, the changes also go to the later events in the event's series.
  def update
    if params[:apply_to] == "later" && @event.in_series?
      updated = @event.update_with_later_events(event_params)
      return render(:edit, status: :unprocessable_content) unless updated

      redirect_to @event, notice: "Event and #{helpers.pluralize(updated, 'later event')} updated."
    elsif @event.update(event_params)
      redirect_to @event, notice: "Event updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  # With scope=later, also deletes the later events in the event's series.
  def destroy
    destroyed = params[:scope] == "later" ? @event.destroy_with_later_events : (@event.destroy && 1)
    if destroyed
      redirect_to events_path, notice: destroyed == 1 ? "Event deleted." : "#{destroyed} events deleted.", status: :see_other
    else
      redirect_to @event, alert: @event.errors.full_messages.to_sentence, status: :see_other
    end
  end

  # Copies this event's ways to attend and volunteer requests to the later events in its series.
  def copy_extras_to_series
    return redirect_to(@event, alert: "This event isn't part of a series.", status: :see_other) unless @event.in_series?

    copied = @event.event_series.copy_extras_from!(@event)
    redirect_to @event, notice: "Copied to #{helpers.pluralize(copied, 'later event')}.", status: :see_other
  end

  private

  # The sections of the events list (index and embed), from the readable @events.
  def load_listing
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

  # Google Sites shows an embed inside its own sandbox frame on a googleusercontent.com subdomain, and
  # frame-ancestors checks every frame up to the page, so both are needed. The embed has no actions to clickjack.
  GOOGLE_SITES_ANCESTORS = %w[https://sites.google.com https://*.googleusercontent.com].freeze

  # Who may frame the embed: this site, Google Sites, and the pack's domain and its subdomains. The domain is
  # EMBED_DOMAIN, or else APP_HOST's last two labels (pack.example.org -> example.org).
  def embed_frame_ancestors
    domain = ENV["EMBED_DOMAIN"].presence || ENV["APP_HOST"].presence&.split(".")&.last(2)&.join(".")
    pack_sites = domain ? [ "https://#{domain}", "https://*.#{domain}" ] : []

    [ :self, *pack_sites, *GOOGLE_SITES_ANCESTORS ]
  end

  EVENT_FIELDS = %i[title description starts_at ends_at location maps_link packing_list_url contact_id rsvp_ready rsvp_deadline_at adults_only featured program_year_id program_year_start_year].freeze

  def event_params
    params.expect(event: EVENT_FIELDS)
  end

  # Only a new event can be made to repeat (CanCanCan uses this for create).
  def create_params
    params.expect(event: EVENT_FIELDS + %i[repeat_every_weeks repeat_until])
  end
end
