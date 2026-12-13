class PeopleController < ApplicationController
  before_action :authenticate_family!
  before_action :set_family, only: %i[new create]
  before_action :set_person, only: %i[show edit update destroy]

  def show
    authorize! :read, @person
  end

  def new
    @person = @family.people.build
    authorize! :create, @person
  end

  def create
    @person = @family.people.build(person_params)
    authorize! :create, @person

    if @person.save
      redirect_to family_path(@family), notice: "#{@person.full_name} was added."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    authorize! :update, @person
  end

  def update
    authorize! :update, @person

    if @person.update(person_params)
      redirect_to family_path(@family), notice: "#{@person.full_name} was updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    authorize! :destroy, @person
    @person.destroy!
    redirect_to family_path(@family), notice: "#{@person.full_name} was deleted.", status: :see_other
  end

  private

  def set_family
    @family = Family.find(params[:family_id])
  end

  def set_person
    @person = Person.find(params[:id])
    @family = @person.family
  end

  # The family is fixed by the URL and can't be reassigned.
  def person_params
    params.expect(person: %i[
      prefix first_name middle_name last_name suffix nickname den gender age grade email phone_number active
      scouting_america_id registration_status registration_expires_on syt_status syt_completed_on syt_expires_on
    ])
  end
end
