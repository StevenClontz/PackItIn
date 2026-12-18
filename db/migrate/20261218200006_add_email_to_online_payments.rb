# Which of the family's addresses the Stripe customer and receipt used for this payment.
class AddEmailToOnlinePayments < ActiveRecord::Migration[8.1]
  def change
    add_column :online_payments, :email, :string
  end
end
