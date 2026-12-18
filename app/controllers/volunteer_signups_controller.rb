# Signing people up for an event's volunteer requests. Families sign up their own people (with optional notes),
# edit those notes and withdraw until the event ends; admins can do all of it for anyone at any time.
class VolunteerSignupsController < ApplicationController
  before_action :authenticate_family!
  before_action :set_event_and_request
  before_action :require_open_volunteering
  before_action :set_signup, only: %i[update destroy]

  # POST with volunteer_signup[person_id] and optional volunteer_signup[notes].
  def create
    person = Person.find(params.dig(:volunteer_signup, :person_id))
    @signup = @volunteer_request.volunteer_signups.build(person: person, notes: params.dig(:volunteer_signup, :notes))
    authorize! :create, @signup

    if @signup.save
      redirect_to back_path, notice: "#{person.full_name} is signed up for #{@volunteer_request.name}.", status: :see_other
    else
      redirect_to back_path, alert: "#{person.full_name}: #{@signup.errors.full_messages.to_sentence}.", status: :see_other
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to back_path, alert: "#{person.full_name} is already signed up for #{@volunteer_request.name}.", status: :see_other
  end

  # Only the notes can change; to volunteer someone else, withdraw and sign them up.
  def update
    authorize! :update, @signup

    if @signup.update(notes: params.dig(:volunteer_signup, :notes))
      redirect_to back_path, notice: "Note saved.", status: :see_other
    else
      redirect_to back_path, alert: @signup.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def destroy
    authorize! :destroy, @signup
    @signup.destroy!
    redirect_to back_path, notice: "#{@signup.person.full_name} is no longer signed up for #{@volunteer_request.name}.", status: :see_other
  end

  private

  # Back to the Volunteers needed page when the form came from there (a fixed value, not a URL), else the event.
  def back_path
    params[:return_to] == "volunteers" ? volunteer_path : event_path(@event)
  end

  def set_event_and_request
    @event = Event.find(params[:event_id])
    @volunteer_request = @event.volunteer_requests.find(params[:volunteer_request_id])
  end

  def set_signup
    @signup = @volunteer_request.volunteer_signups.find(params[:id])
  end

  # The Ability enforces this too; checking here first gives families a clearer message.
  def require_open_volunteering
    return if current_family.admin? || @event.volunteering_open?

    redirect_to back_path, alert: "This event is over, so volunteer sign-ups are closed.", status: :see_other
  end
end
