# Admins upload a Scouting America Roster Report (see RosterImport). The upload is previewed as a dry run;
# the preview's form carries the roster text back, with the changes ticked to make and whoever is ticked to
# be marked inactive, to import it.
class RosterImportsController < ApplicationController
  before_action :authenticate_family!
  before_action { authorize! :import, Person }

  def new
  end

  def create
    if params[:confirm].present?
      @import = RosterImport.new(params[:roster_csv].to_s, selected: Array(params[:changes]), deactivate_ids: params[:person_ids]).run
      render :show
    else
      file = params[:roster_file]
      return failed("Choose a roster CSV file to import.") unless file.respond_to?(:read)
      return failed("The roster is larger than #{RosterImport::MAX_BYTES / 1.megabyte} MB.") if file.size > RosterImport::MAX_BYTES

      @roster_csv = RosterImport.read_text(file.read)
      @import = RosterImport.new(@roster_csv, dry_run: true).run
      render :preview
    end
  rescue RosterImport::Error, ActiveRecord::RecordInvalid => e
    failed(e.message)
  end

  private

  def failed(message)
    flash.now[:alert] = message
    render :new, status: :unprocessable_content
  end
end
