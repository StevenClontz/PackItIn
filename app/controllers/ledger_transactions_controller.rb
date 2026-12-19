# Recording, browsing, editing and voiding ledger transactions: admins only. New transactions are
# LedgerTransaction forms; recorded ones are LedgerEntry records (a double_entry transfer's two lines).
class LedgerTransactionsController < ApplicationController
  PER_PAGE = 100

  before_action :authenticate_family!
  before_action { authorize! :manage, LedgerTransaction }
  before_action :set_entry, only: %i[show edit update destroy]

  def index
    @account_reference = params[:account].presence
    account = LedgerEntry.account_for(@account_reference) if @account_reference
    credits = @account_reference && account.nil? ? DoubleEntry::Line.none : LedgerEntry.credit_lines(account: account)

    @total = credits.count
    @pages = [ (@total / PER_PAGE.to_f).ceil, 1 ].max
    @page = params[:page].to_i.clamp(1, @pages)
    @entries = LedgerEntry.load(credits.order(id: :desc).offset((@page - 1) * PER_PAGE).limit(PER_PAGE))
  end

  def show
  end

  def new
    # An account's "New transaction" link passes it as `to`.
    @ledger_transaction = LedgerTransaction.new(date: Time.zone.today, to: params[:to].presence)
  end

  def create
    @ledger_transaction = LedgerTransaction.new(ledger_transaction_params.merge(admin: current_family))

    if @ledger_transaction.save
      redirect_to statement_path_for(@ledger_transaction.subject), notice: "Transaction recorded."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @entry.update(entry_params)
      if @entry.replacement
        redirect_to ledger_transaction_path(@entry.replacement),
                    notice: "Amount changed: the original transaction was voided and this one recorded in its place."
      else
        redirect_to ledger_transaction_path(@entry), notice: "Transaction updated."
      end
    else
      render :edit, status: :unprocessable_content
    end
  end

  # Voids: records a reversing transaction (the ledger never forgets).
  def destroy
    if @entry.void(admin: current_family)
      redirect_to ledger_transaction_path(@entry), notice: "Transaction voided.", status: :see_other
    else
      redirect_to ledger_transaction_path(@entry), alert: @entry.errors.full_messages.to_sentence, status: :see_other
    end
  end

  private

  def set_entry
    @entry = LedgerEntry.find(params[:id])
  end

  # `admin` is always the signed-in family, never a parameter.
  def ledger_transaction_params
    params.expect(ledger_transaction: %i[from to amount memo date payee check_number tender_type reconciled])
  end

  def entry_params
    params.expect(ledger_entry: [ :date, :amount, *LedgerEntry::DETAILS ])
  end

  def statement_path_for(account_owner)
    case account_owner
    when Family then family_account_path(account_owner)
    when Event then event_account_path(account_owner)
    else fund_path(account_owner)
    end
  end
end
