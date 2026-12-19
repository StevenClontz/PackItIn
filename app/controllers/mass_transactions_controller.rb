# Charging or crediting many Scout Accounts at once (MassTransaction): admins only. The form is previewed first,
# listing every eligible family with its amount; the preview's form carries the details back, with the families
# ticked to include, to record it.
class MassTransactionsController < ApplicationController
  PER_PAGE = 50

  before_action :authenticate_family!
  before_action { authorize! :manage, LedgerTransaction }
  before_action :set_mass_transaction, only: %i[show destroy]

  def index
    @mass_transactions = MassTransaction.newest_first.includes(:admin).limit(PER_PAGE).to_a
    @standing = MassTransaction.standing_totals(@mass_transactions)
  end

  def show
    @entries = @mass_transaction.entries
  end

  def new
    @mass_transaction = MassTransaction.new(direction: "charge", basis: "youth", recorded_on: Time.zone.today)
  end

  def create
    @mass_transaction = MassTransaction.new(mass_transaction_params.merge(admin: current_family))

    if params[:confirm].present?
      if @mass_transaction.record(family_ids: params[:family_ids])
        redirect_to mass_transaction_path(@mass_transaction), notice: "Recorded #{@mass_transaction.entries.size} transactions."
      else
        preview
      end
    elsif @mass_transaction.valid?
      preview
    else
      render :new, status: :unprocessable_content
    end
  end

  # Voids every entry of the batch still standing.
  def destroy
    if @mass_transaction.void(admin: current_family)
      redirect_to mass_transaction_path(@mass_transaction), notice: "Batch voided.", status: :see_other
    else
      redirect_to mass_transaction_path(@mass_transaction), alert: @mass_transaction.errors.full_messages.to_sentence, status: :see_other
    end
  end

  private

  def set_mass_transaction
    @mass_transaction = MassTransaction.find(params[:id])
  end

  # The preview, with the families ticked as submitted (all of them the first time).
  def preview
    @lines = @mass_transaction.eligible_lines
    @selected_ids = params[:confirm].present? ? Array(params[:family_ids]).map(&:to_i) : @lines.map { |line| line.family.id }
    render :preview, status: (@mass_transaction.errors.any? ? :unprocessable_content : :ok)
  end

  # `admin` is always the signed-in family, never a parameter.
  def mass_transaction_params
    params.expect(mass_transaction: %i[direction basis rate_dollars counterparty memo recorded_on])
  end
end
