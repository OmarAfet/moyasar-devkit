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

ActiveRecord::Schema[8.1].define(version: 2026_12_29_234538) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "deliveries", force: :cascade do |t|
    t.bigint "event_id", null: false
    t.string "target_url", null: false
    t.integer "status_code"
    t.integer "duration_ms"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_deliveries_on_event_id"
  end

  create_table "endpoints", force: :cascade do |t|
    t.string "name", null: false
    t.string "token", null: false
    t.string "cli_token_digest", null: false
    t.text "shared_secret", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "moyasar_secret_key"
    t.text "moyasar_publishable_key"
    t.index ["cli_token_digest"], name: "index_endpoints_on_cli_token_digest", unique: true
    t.index ["token"], name: "index_endpoints_on_token", unique: true
  end

  create_table "events", force: :cascade do |t|
    t.bigint "endpoint_id", null: false
    t.string "moyasar_event_id", null: false
    t.string "event_type", null: false
    t.boolean "live", default: false, null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "received_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["endpoint_id", "moyasar_event_id"], name: "index_events_on_endpoint_id_and_moyasar_event_id", unique: true
    t.index ["endpoint_id", "received_at"], name: "index_events_on_endpoint_id_and_received_at"
    t.index ["endpoint_id"], name: "index_events_on_endpoint_id"
  end

  add_foreign_key "deliveries", "events"
  add_foreign_key "events", "endpoints"
end
