# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_20_221845) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "double_entry_account_balances", force: :cascade do |t|
    t.string "account", null: false
    t.bigint "balance", null: false
    t.datetime "created_at", null: false
    t.string "scope"
    t.datetime "updated_at", null: false
    t.index ["account"], name: "index_account_balances_on_account"
    t.index ["scope", "account"], name: "index_account_balances_on_scope_and_account", unique: true
  end

  create_table "double_entry_line_checks", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "errors_found", null: false
    t.integer "last_line_id", null: false
    t.text "log"
    t.datetime "updated_at", null: false
    t.index ["created_at", "last_line_id"], name: "line_checks_created_at_last_line_id_idx"
  end

  create_table "double_entry_lines", force: :cascade do |t|
    t.string "account", null: false
    t.bigint "amount", null: false
    t.bigint "balance", null: false
    t.string "code", null: false
    t.datetime "created_at", null: false
    t.integer "detail_id"
    t.string "detail_type"
    t.json "metadata"
    t.string "partner_account", null: false
    t.integer "partner_id"
    t.string "partner_scope"
    t.string "scope"
    t.datetime "updated_at", null: false
    t.date "effective_date", null: false
    t.index ["account", "code", "created_at"], name: "lines_account_code_created_at_idx"
    t.index ["account", "created_at"], name: "lines_account_created_at_idx"
    t.index ["scope", "account", "created_at"], name: "lines_scope_account_created_at_idx"
    t.index ["scope", "account", "id"], name: "lines_scope_account_id_idx"
  end

  create_table "event_series", force: :cascade do |t|
    t.integer "interval_weeks", null: false
    t.date "until_on", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "events", force: :cascade do |t|
    t.datetime "announced_at"
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "ends_at"
    t.datetime "payment_reminder_sent_at"
    t.datetime "rsvp_deadline_at"
    t.datetime "rsvp_reminder_sent_at"
    t.datetime "starts_at"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.boolean "rsvp_ready", default: false, null: false
    t.string "packing_list_url"
    t.integer "contact_id"
    t.boolean "adults_only", default: false, null: false
    t.integer "program_year_id", null: false
    t.integer "event_series_id"
    t.boolean "featured", default: false, null: false
    t.string "location"
    t.string "maps_link"
    t.index ["contact_id"], name: "index_events_on_contact_id"
    t.index ["event_series_id"], name: "index_events_on_event_series_id"
    t.index ["program_year_id"], name: "index_events_on_program_year_id"
    t.index ["starts_at"], name: "index_events_on_starts_at"
  end

  create_table "families", force: :cascade do |t|
    t.boolean "admin", default: false, null: false
    t.string "city", null: false
    t.datetime "created_at", null: false
    t.string "encrypted_password", default: "", null: false
    t.integer "login_code_attempts", default: 0, null: false
    t.string "login_code_digest"
    t.datetime "login_code_sent_at"
    t.string "name", null: false
    t.datetime "remember_created_at"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.integer "state", null: false
    t.string "street_address", null: false
    t.datetime "updated_at", null: false
    t.string "username", null: false
    t.string "zip", null: false
    t.integer "failed_attempts", default: 0, null: false
    t.datetime "locked_at"
    t.datetime "login_code_window_started_at"
    t.integer "login_codes_sent_in_window", default: 0, null: false
    t.integer "login_code_failures_in_window", default: 0, null: false
    t.boolean "hidden_from_login_list", default: false, null: false
    t.index ["reset_password_token"], name: "index_families_on_reset_password_token", unique: true
    t.index ["username"], name: "index_families_on_username", unique: true
  end

  create_table "funds", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.datetime "archived_at"
    t.integer "program_year_id"
    t.string "system_key"
    t.index ["program_year_id", "name"], name: "index_funds_on_program_year_id_and_name", unique: true
    t.index ["program_year_id"], name: "index_funds_on_program_year_id"
    t.index ["system_key"], name: "index_funds_on_system_key", unique: true
  end

  create_table "leaderships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "den"
    t.integer "person_id", null: false
    t.integer "role", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id", "role", "den"], name: "index_leaderships_on_person_id_and_role_and_den", unique: true
    t.index ["person_id"], name: "index_leaderships_on_person_id"
  end

  create_table "mass_transactions", force: :cascade do |t|
    t.string "direction", null: false
    t.string "basis", null: false
    t.bigint "rate_cents", null: false
    t.string "counterparty", null: false
    t.string "memo"
    t.date "recorded_on", null: false
    t.integer "admin_id"
    t.datetime "voided_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_id"], name: "index_mass_transactions_on_admin_id"
  end

  create_table "online_payments", force: :cascade do |t|
    t.integer "family_id", null: false
    t.integer "event_id"
    t.bigint "amount_cents", null: false
    t.bigint "fee_cents", null: false
    t.bigint "event_cents"
    t.bigint "event_paid_cents"
    t.integer "status", default: 0, null: false
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "email"
    t.index ["event_id"], name: "index_online_payments_on_event_id"
    t.index ["family_id"], name: "index_online_payments_on_family_id"
    t.index ["stripe_checkout_session_id"], name: "index_online_payments_on_stripe_checkout_session_id", unique: true
  end

  create_table "pay_charges", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "subscription_id"
    t.string "processor_id", null: false
    t.integer "amount", null: false
    t.string "currency"
    t.integer "application_fee_amount"
    t.integer "amount_refunded"
    t.json "metadata"
    t.json "data"
    t.string "stripe_account"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.json "object"
    t.index ["customer_id", "processor_id"], name: "index_pay_charges_on_customer_id_and_processor_id", unique: true
    t.index ["subscription_id"], name: "index_pay_charges_on_subscription_id"
  end

  create_table "pay_customers", force: :cascade do |t|
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "processor", null: false
    t.string "processor_id"
    t.boolean "default"
    t.json "data"
    t.string "stripe_account"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.json "object"
    t.index ["owner_type", "owner_id", "deleted_at"], name: "pay_customer_owner_index", unique: true
    t.index ["processor", "processor_id"], name: "index_pay_customers_on_processor_and_processor_id", unique: true
  end

  create_table "pay_merchants", force: :cascade do |t|
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "processor", null: false
    t.string "processor_id"
    t.boolean "default"
    t.json "data"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.index ["owner_type", "owner_id", "processor"], name: "index_pay_merchants_on_owner_type_and_owner_id_and_processor"
  end

  create_table "pay_payment_methods", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.string "processor_id", null: false
    t.boolean "default"
    t.string "payment_method_type"
    t.json "data"
    t.string "stripe_account"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.index ["customer_id", "processor_id"], name: "index_pay_payment_methods_on_customer_id_and_processor_id", unique: true
  end

  create_table "pay_subscriptions", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.string "name", null: false
    t.string "processor_id", null: false
    t.string "processor_plan", null: false
    t.integer "quantity", default: 1, null: false
    t.string "status", null: false
    t.datetime "current_period_start", precision: nil
    t.datetime "current_period_end", precision: nil
    t.datetime "trial_ends_at", precision: nil
    t.datetime "ends_at", precision: nil
    t.boolean "metered"
    t.string "pause_behavior"
    t.datetime "pause_starts_at", precision: nil
    t.datetime "pause_resumes_at", precision: nil
    t.decimal "application_fee_percent", precision: 8, scale: 2
    t.json "metadata"
    t.json "data"
    t.string "stripe_account"
    t.string "payment_method_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.json "object"
    t.index ["customer_id", "processor_id"], name: "index_pay_subscriptions_on_customer_id_and_processor_id", unique: true
    t.index ["metered"], name: "index_pay_subscriptions_on_metered"
    t.index ["pause_starts_at"], name: "index_pay_subscriptions_on_pause_starts_at"
  end

  create_table "pay_webhooks", force: :cascade do |t|
    t.string "processor"
    t.string "event_type"
    t.json "event"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "people", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "den", null: false
    t.string "email"
    t.boolean "email_opt_out", default: false, null: false
    t.integer "family_id", null: false
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.string "phone_number"
    t.string "scouting_america_id"
    t.datetime "updated_at", null: false
    t.boolean "active", default: true, null: false
    t.string "prefix"
    t.string "middle_name"
    t.string "suffix"
    t.string "nickname"
    t.integer "gender"
    t.integer "age"
    t.integer "grade"
    t.string "syt_status"
    t.date "syt_completed_on"
    t.date "syt_expires_on"
    t.string "registration_status"
    t.date "registration_expires_on"
    t.date "scouting_america_synced_on"
    t.index ["email"], name: "index_people_on_email", unique: true
    t.index ["family_id"], name: "index_people_on_family_id"
    t.index ["phone_number"], name: "index_people_on_phone_number", unique: true
  end

  create_table "program_years", force: :cascade do |t|
    t.integer "start_year", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["start_year"], name: "index_program_years_on_start_year", unique: true
  end

  create_table "receipts", force: :cascade do |t|
    t.integer "family_id", null: false
    t.bigint "amount_cents", null: false
    t.string "purpose", null: false
    t.date "spent_on"
    t.integer "status", default: 0, null: false
    t.integer "decided_by_id"
    t.datetime "decided_at"
    t.string "decision_note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["decided_by_id"], name: "index_receipts_on_decided_by_id"
    t.index ["family_id"], name: "index_receipts_on_family_id"
    t.index ["status"], name: "index_receipts_on_status"
  end

  create_table "rsvp_options", force: :cascade do |t|
    t.bigint "cost_cents"
    t.datetime "created_at", null: false
    t.text "description"
    t.integer "event_id", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.bigint "youth_cost_cents"
    t.index ["event_id", "name"], name: "index_rsvp_options_on_event_id_and_name", unique: true
    t.index ["event_id"], name: "index_rsvp_options_on_event_id"
  end

  create_table "rsvps", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "event_id", null: false
    t.integer "person_id", null: false
    t.integer "rsvp_option_id"
    t.integer "status", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id", "person_id"], name: "index_rsvps_on_event_id_and_person_id", unique: true
    t.index ["event_id"], name: "index_rsvps_on_event_id"
    t.index ["person_id"], name: "index_rsvps_on_person_id"
    t.index ["rsvp_option_id"], name: "index_rsvps_on_rsvp_option_id"
  end

  create_table "volunteer_requests", force: :cascade do |t|
    t.integer "event_id", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "slots"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id", "name"], name: "index_volunteer_requests_on_event_id_and_name", unique: true
    t.index ["event_id"], name: "index_volunteer_requests_on_event_id"
  end

  create_table "volunteer_signups", force: :cascade do |t|
    t.integer "volunteer_request_id", null: false
    t.integer "person_id", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_volunteer_signups_on_person_id"
    t.index ["volunteer_request_id", "person_id"], name: "index_volunteer_signups_on_volunteer_request_id_and_person_id", unique: true
    t.index ["volunteer_request_id"], name: "index_volunteer_signups_on_volunteer_request_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "events", "event_series"
  add_foreign_key "events", "people", column: "contact_id", on_delete: :nullify
  add_foreign_key "events", "program_years"
  add_foreign_key "funds", "program_years"
  add_foreign_key "leaderships", "people"
  add_foreign_key "mass_transactions", "families", column: "admin_id", on_delete: :nullify
  add_foreign_key "online_payments", "events"
  add_foreign_key "online_payments", "families"
  add_foreign_key "pay_charges", "pay_customers", column: "customer_id"
  add_foreign_key "pay_charges", "pay_subscriptions", column: "subscription_id"
  add_foreign_key "pay_payment_methods", "pay_customers", column: "customer_id"
  add_foreign_key "pay_subscriptions", "pay_customers", column: "customer_id"
  add_foreign_key "people", "families"
  add_foreign_key "receipts", "families"
  add_foreign_key "receipts", "families", column: "decided_by_id", on_delete: :nullify
  add_foreign_key "rsvp_options", "events"
  add_foreign_key "rsvps", "events"
  add_foreign_key "rsvps", "people"
  add_foreign_key "rsvps", "rsvp_options", on_delete: :nullify
  add_foreign_key "volunteer_requests", "events"
  add_foreign_key "volunteer_signups", "people"
  add_foreign_key "volunteer_signups", "volunteer_requests"
end
