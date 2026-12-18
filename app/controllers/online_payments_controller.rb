# A family paying through Stripe Checkout (see OnlinePayment): reloading its Scout Account, or paying
# what an event costs when the Scout Account can't cover it. Always the signed-in family's own.
class OnlinePaymentsController < ApplicationController
  before_action :authenticate_family!
  before_action :require_stripe, only: %i[new create]

  # GET /online_payments/new: the reload form.
  def new
    authorize! :reload, current_family
    @online_payment = OnlinePayment.for_reload(current_family, nil)
  end

  # POST /online_payments with `amount` (a reload) or `event_id` and `amount_cents` (what the event payment
  # was shown as). Sends the family to Stripe.
  def create
    if params[:event_id].present?
      @event = Event.find(params[:event_id])
      authorize! :pay, @event
      @online_payment = OnlinePayment.for_event(current_family, @event, expected_cents: params[:amount_cents])
      unless @online_payment
        return redirect_to @event, alert: "The amount due changed. Please review it and try again.", status: :see_other
      end
    else
      authorize! :reload, current_family
      @online_payment = OnlinePayment.for_reload(current_family, Ledger.parse_dollars(params[:amount]))
      return render_reload_error(params[:amount]) unless @online_payment.amount_cents && @online_payment.valid?
    end

    @online_payment.email_choice = params[:email]
    @online_payment.save!
    url = @online_payment.start_checkout(return_url: online_payment_url(@online_payment), cancel_url: origin_url)
    redirect_to url, allow_other_host: true, status: :see_other
  rescue Pay::Error, Stripe::StripeError => error
    Rails.logger.error("Stripe checkout failed: #{error.message}")
    redirect_to origin_url, alert: "We couldn't start the Stripe payment. Please try again later.", status: :see_other
  end

  # GET /online_payments/:id?stripe_checkout_session_id=...: where Stripe sends the family back after paying.
  def show
    @online_payment = OnlinePayment.find(params[:id])
    authorize! :show, @online_payment
    @event = @online_payment.event

    session_id = params[:stripe_checkout_session_id]
    if @online_payment.pending? && session_id.present? && session_id == @online_payment.stripe_checkout_session_id
      @online_payment.fulfill(OnlinePayment.retrieve_checkout_session(session_id))
      @online_payment.reload
    end

    if @online_payment.completed?
      redirect_to origin_url, notice: completed_notice, status: :see_other
    elsif @online_payment.failed?
      redirect_to origin_url, alert: "This Stripe payment failed, so nothing was added to our Scout Account.", status: :see_other
    else
      redirect_to origin_url, alert: "We haven't heard from Stripe that this payment went through yet. " \
                                     "Check back shortly; you won't be charged twice.", status: :see_other
    end
  rescue Pay::Error, Stripe::StripeError => error
    Rails.logger.error("Stripe checkout lookup failed: #{error.message}")
    redirect_to origin_url, alert: "We couldn't confirm the payment with Stripe yet. Check back shortly.", status: :see_other
  end

  private

  def require_stripe
    redirect_to root_path, alert: "Stripe payments aren't available.", status: :see_other unless OnlinePayment.enabled?
  end

  # Where the payment started: the event, or the family's Scout Account.
  def origin_url
    @event ? event_url(@event) : family_account_url(current_family)
  end

  def render_reload_error(input)
    message = if input.to_s.strip.blank? then "Enter an amount"
    elsif @online_payment.amount_cents.nil? then "Enter a dollar amount such as 25 or 25.50"
    else "Enter an amount between $0.01 and #{OnlinePayment::MAX_AMOUNT.format}"
    end
    @online_payment.errors.clear
    @online_payment.errors.add(:base, message)
    @amount = input
    @email = params[:email]
    render :new, status: :unprocessable_content
  end

  def completed_notice
    payment = @online_payment
    notice = "Paid #{payment.charge.format} with Stripe. #{payment.amount.format} went into our Scout Account " \
             "(after the #{payment.fee.format} processing fee)"
    notice += payment.event_paid.positive? ? " and #{payment.event_paid.format} paid for #{@event.title}." : "."
    notice
  end
end
