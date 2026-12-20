class FamiliesController < ApplicationController
  before_action :authenticate_family!
  load_and_authorize_resource except: :password_reset

  rate_limit to: 5, within: 15.minutes, only: :password_reset,
             with: -> { redirect_to family_path(current_family), alert: "Too many password emails requested. Please try again later." }

  def index
    @active_families, @inactive_families = Family.partition_by_active(@families.order(:username))
  end

  def show
    @people, @inactive_people = @family.people.order(:last_name, :first_name).partition(&:active?)
    @recent_lines = @family.ledger_lines.limit(Family::RECENT_ACTIVITY).to_a if can?(:view_account, @family)
    if can?(:create, Receipt.new(family: @family))
      @receipts = @family.receipts.includes(files_attachments: :blob).newest_first.to_a
      @reimbursed_ids = Receipt.reimbursed_ids(@receipts)
    end
  end

  def new
  end

  def create
    if @family.save
      redirect_to @family, notice: "Family created."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @family.update(update_params)
      redirect_to @family, notice: "Family updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  # POST /families/:id/password_reset
  # A family changes its own password only through the emailed reset link, so a session left open on a
  # shared computer can't be used to lock the family out. Only ever for your own family.
  def password_reset
    raise CanCan::AccessDenied unless params[:id].to_i == current_family.id

    @family = current_family
    addresses = @family.email_addresses
    if addresses.any?
      @family.send_reset_password_instructions
      redirect_to @family, notice: "We've emailed a link to change your password to #{addresses.map { |email| helpers.masked_email(email) }.to_sentence}."
    else
      redirect_to @family, alert: "Add an adult's email address to your family first, or ask an admin to set a password."
    end
  end

  private

  # Only admins may set `admin`, and never on themselves, so the last admin can't be demoted.
  # Passwords are set when a family is created, or by an admin for another family; a family changes
  # its own through the emailed link (#password_reset).
  def family_params
    permitted = %i[username name street_address city state zip hidden_from_login_list]
    permitted.push(:password, :password_confirmation) if sets_password?(@family)
    permitted << :admin if current_family.admin? && @family != current_family
    params.expect(family: permitted)
  end

  # nil while CanCan builds a new family from family_params (create).
  def sets_password?(family)
    family.nil? || family.new_record? || (current_family.admin? && family != current_family)
  end
  helper_method :sets_password?

  # A blank password field means "keep the current password".
  def update_params
    family_params.tap do |attrs|
      attrs.delete(:password) if attrs[:password].blank?
      attrs.delete(:password_confirmation) if attrs[:password_confirmation].blank?
    end
  end
end
