class FundsController < ApplicationController
  before_action :authenticate_family!
  load_and_authorize_resource

  def index
    active, @archived_funds = @funds.includes(:program_year).order(:name).partition { |fund| !fund.archived? }
    # Pack-wide funds first, then each program year's funds, newest year first.
    @pack_funds, year_funds = active.partition { |fund| fund.program_year.nil? }
    @funds_by_year = year_funds.group_by(&:program_year).sort_by { |year, _funds| -year.start_year }
    @current_start_year = ProgramYear.start_year_for(Time.current)
    @bank_balance = Ledger.total_held
    @uncommitted_balance = Ledger.uncommitted_balance
    # Scout Accounts and Event Accounts are admin-only, pending a future transparency dashboard.
    @families, @inactive_families = Family.partition_by_active(Family.accessible_by(current_ability, :view_account).order(:name))
    # Only Event Accounts with a non-zero balance; the rest are reached from their events.
    nonzero_event_ids = Ledger.balances(:event).reject { |_id, balance| balance.zero? }.keys
    @events = Event.accessible_by(current_ability, :view_account).where(id: nonzero_event_ids).order(starts_at: :desc)
  end

  def show
    @lines = @fund.ledger_lines.limit(AccountsController::STATEMENT_LINES)
  end

  def new
  end

  def create
    if @fund.save
      redirect_to @fund, notice: "Fund created."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @fund.update(fund_params)
      redirect_to @fund, notice: "Fund updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def archive
    if @fund.archive
      redirect_to @fund, notice: "#{@fund.name} archived. It's read-only until it's unarchived.", status: :see_other
    else
      redirect_to @fund, alert: @fund.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def unarchive
    if @fund.unarchive
      redirect_to @fund, notice: "#{@fund.name} unarchived.", status: :see_other
    else
      redirect_to @fund, alert: @fund.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def destroy
    if @fund.destroy
      redirect_to funds_path, notice: "Fund deleted.", status: :see_other
    else
      redirect_to @fund, alert: @fund.errors.full_messages.to_sentence, status: :see_other
    end
  end

  private

  def fund_params
    params.expect(fund: %i[name description program_year_id])
  end
end
