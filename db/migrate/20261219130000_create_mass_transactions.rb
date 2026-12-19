class CreateMassTransactions < ActiveRecord::Migration[8.1]
  def change
    create_table :mass_transactions do |t|
      t.string :direction, null: false
      t.string :basis, null: false
      t.bigint :rate_cents, null: false
      t.string :counterparty, null: false
      t.string :memo
      t.date :recorded_on, null: false
      t.references :admin, foreign_key: { to_table: :families, on_delete: :nullify }
      t.datetime :voided_at
      t.timestamps
    end
  end
end
