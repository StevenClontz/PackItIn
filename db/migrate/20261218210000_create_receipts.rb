class CreateReceipts < ActiveRecord::Migration[8.1]
  def change
    create_table :receipts do |t|
      t.references :family, null: false, foreign_key: true
      t.bigint :amount_cents, null: false
      t.string :purpose, null: false
      t.date :spent_on
      t.integer :status, null: false, default: 0
      t.references :decided_by, foreign_key: { to_table: :families, on_delete: :nullify }
      t.datetime :decided_at
      t.string :decision_note
      t.timestamps
    end
    add_index :receipts, :status
  end
end
