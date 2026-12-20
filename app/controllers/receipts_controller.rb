# Receipts families submit to be paid back (see Receipt). Families submit them from the nav, see them on their family
# page and manage their own while pending; the index is admins' review queue, where they accept or decline them (or
# change their minds) and reimburse accepted ones.
class ReceiptsController < ApplicationController
  include SandboxedFiles
  # Images browsers show inline (sandboxed, see SandboxedFiles); other files (PDFs, HEIC photos) are linked and
  # download rather than open from our origin, since PDF viewers run embedded scripts and can't be sandboxed.
  INLINE_IMAGE_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
  helper_method :inline_image?

  before_action :authenticate_family!
  load_and_authorize_resource
  sandbox_served_files only: :file

  def index
    @receipts = @receipts.includes(:family, files_attachments: :blob).newest_first
    @family = Family.find_by(id: params[:family_id]) if params[:family_id].present?
    @receipts = @receipts.where(family: @family) if @family
    @reimbursed_ids = Receipt.reimbursed_ids(@receipts)
    # Waiting on an admin: to decide, or to pay back. Then everything settled: reimbursed, or declined.
    @pending, decided = @receipts.partition(&:pending?)
    @declined, accepted = decided.partition(&:declined?)
    @reimbursed, @awaiting = accepted.partition { |receipt| @reimbursed_ids.include?(receipt.id) }
  end

  def show
    @reimbursement = @receipt.reimbursement_entry
  end

  def new
    @receipt.spent_on ||= Time.zone.today
    @receipt.family ||= Family.find_by(id: params[:family_id]) if current_family.admin?
  end

  def create
    @receipt.family ||= current_family
    if @receipt.save
      redirect_to @receipt, notice: "Receipt submitted. An administrator will review it."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  # New files are added to the ones already attached; checked ones are removed.
  def update
    attributes = receipt_params
    uploads = Array(attributes.delete(:files)).compact_blank
    removed = Array(params.dig(:receipt, :remove_file_ids)).map(&:to_i)
    kept = @receipt.files.reject { |file| removed.include?(file.id) }.map(&:blob)
    @receipt.assign_attributes(attributes)
    @receipt.files = kept + uploads if uploads.any? || removed.any?

    if @receipt.save
      redirect_to @receipt, notice: "Receipt updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @receipt.destroy!
    redirect_to helpers.receipts_home_path(@receipt.family), notice: "Receipt #{@receipt.pending? ? 'withdrawn' : 'deleted'}.", status: :see_other
  end

  def accept
    if @receipt.accept(current_family)
      redirect_to @receipt, notice: "Receipt accepted. Reimburse it when the money goes out.", status: :see_other
    else
      redirect_to @receipt, alert: @receipt.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def decline
    if @receipt.decline(current_family, note: params[:decision_note])
      redirect_to @receipt, notice: "Receipt declined.", status: :see_other
    else
      redirect_to @receipt, alert: @receipt.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def reopen
    if @receipt.reopen
      redirect_to @receipt, notice: "Receipt moved back to pending.", status: :see_other
    else
      redirect_to @receipt, alert: @receipt.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def reimburse
    reimbursement = params.expect(reimbursement: %i[from method check_number date])
    if @receipt.reimburse(admin: current_family, from: reimbursement[:from], method: reimbursement[:method],
                          check_number: reimbursement[:check_number], date: reimbursement[:date])
      redirect_to @receipt, notice: "Reimbursed #{@receipt.amount.format}.", status: :see_other
    else
      @reimbursement_form = reimbursement
      @reimbursement = @receipt.reimbursement_entry
      render :show, status: :unprocessable_content
    end
  end

  # Receipts are private to the family and admins, so files are sent through here rather than by blob URL.
  def file
    attachment = @receipt.files.find(params[:attachment_id])
    blob = attachment.blob
    disposition = INLINE_IMAGE_TYPES.include?(blob.content_type) ? "inline" : "attachment"
    send_data blob.download, filename: blob.filename.to_s, type: blob.content_type, disposition: disposition
  end

  private

  def inline_image?(file)
    INLINE_IMAGE_TYPES.include?(file.blob.content_type)
  end

  # Only admins choose the family (submitting for one); a family's receipts are always its own.
  def receipt_params
    permitted = [ :purpose, :amount_dollars, :spent_on, { files: [] } ]
    permitted << :family_id if current_family.admin? && action_name.in?(%w[new create])
    params.fetch(:receipt, {}).permit(*permitted)
  end
end
