# Tasks admins ask for help with on an event ("Bring snacks"). Families sign up on the event page (VolunteerSignupsController).
class VolunteerRequestsController < ApplicationController
  before_action :authenticate_family!
  before_action :set_event
  before_action :set_volunteer_request, only: %i[edit update destroy]

  def new
    @volunteer_request = @event.volunteer_requests.build
    authorize! :create, @volunteer_request
  end

  def create
    @volunteer_request = @event.volunteer_requests.build(volunteer_request_params)
    authorize! :create, @volunteer_request

    if @volunteer_request.save
      redirect_to @event, notice: "Volunteer request added."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    authorize! :update, @volunteer_request
  end

  def update
    authorize! :update, @volunteer_request

    if @volunteer_request.update(volunteer_request_params)
      redirect_to @event, notice: "Volunteer request updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    authorize! :destroy, @volunteer_request
    removed = @volunteer_request.volunteer_signups.count
    @volunteer_request.destroy!

    notice = "Volunteer request deleted."
    notice += " #{helpers.pluralize(removed, 'volunteer')} removed." if removed.positive?
    redirect_to @event, notice: notice, status: :see_other
  end

  private

  def set_event
    @event = Event.find(params[:event_id])
  end

  def set_volunteer_request
    @volunteer_request = @event.volunteer_requests.find(params[:id])
  end

  # A blank number of slots means unlimited.
  def volunteer_request_params
    params.expect(volunteer_request: %i[name description slots]).tap do |permitted|
      permitted[:slots] = permitted[:slots].presence if permitted.key?(:slots)
    end
  end
end
