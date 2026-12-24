Rails.application.routes.draw do
  # Devise handles password sign-in and sign-out (under /account, so /families is free for the resourceful CRUD
  # below). Families are created and edited, by admins and by the family itself, through FamiliesController.
  devise_for :families, path: "account", controllers: { passwords: "families/passwords", sessions: "families/sessions" }
  devise_scope :family do
    post "account/sign_in/email", to: "families/email_logins#create", as: :email_login
    get "account/sign_in/code", to: "families/email_logins#code", as: :email_login_code
    post "account/sign_in/code", to: "families/email_logins#verify_code"
    # The token rides in the query string (GET) or form body (POST), never the path, so logs filter it.
    get "account/sign_in/link", to: "families/email_logins#link", as: :email_login_link
    post "account/sign_in/link", to: "families/email_logins#use_link"
  end
  # Families are never deleted: one with no active scout or leader is simply inactive.
  resources :families, except: :destroy do
    member do
      post :password_reset
    end
    resources :people, shallow: true, except: :index do
      resources :leaderships, only: %i[create destroy]
    end
    resource :account, only: :show
  end
  # Funds are never deleted, only archived.
  resources :funds, except: :destroy do
    member do
      patch :archive
      patch :unarchive
    end
  end
  # Destroying a transaction voids it (see LedgerEntry#void).
  resources :ledger_transactions do
    collection do
      get :reconcile
      patch :reconcile, action: :mark_reconciled
    end
  end
  # Charging or crediting many Scout Accounts at once, e.g. dues; destroying a batch voids its transactions.
  resources :mass_transactions, only: %i[index new create show destroy]
  resources :events do
    # A chrome-less copy of the events list for other sites on the pack's domain to show in an iframe.
    collection do
      get :embed
    end
    member do
      post :copy_extras_to_series
    end
    resource :rsvp, only: :update
    resource :payment, only: :create, controller: "event_payments"
    resource :account, only: :show
    resource :announcement, only: %i[new create], controller: "event_announcements"
    resources :rsvp_options, except: %i[index show]
    resources :volunteer_requests, except: %i[index show] do
      resources :volunteer_signups, only: %i[create update destroy]
    end
  end
  # Every date of a recurring event (EventSeries); editing goes through each date's event.
  resources :event_series, only: :show
  # Card payments through Stripe Checkout: Scout Account reloads and event payments (OnlinePayment).
  resources :online_payments, only: %i[new create show]
  # Families asking to be paid back for pack purchases (listed on their family page); the index is admins' review
  # queue, where they accept, decline, reopen and reimburse them.
  resources :receipts do
    member do
      patch :accept
      patch :decline
      patch :reopen
      post :reimburse
      # The receipt's photos and scans, served only to those who can see it (never by a shareable blob URL).
      get "files/:attachment_id", action: :file, as: :file
    end
  end
  resource :dens, only: :show
  # Upload a Scouting America Roster Report, preview it (and pick who's missing to mark inactive), then confirm.
  resource :roster_import, only: %i[new create]
  # Every upcoming event that still needs volunteers, with sign-up forms inline.
  get "volunteer", to: "volunteers#index", as: :volunteer
  get "calendar.ics", to: "calendars#show", as: :calendar, format: false, defaults: { format: :ics }
  patch "people/:id/notifications", to: "notification_preferences#update", as: :person_notifications

  # One-click unsubscribe from pack email. GET only shows a confirmation (mail scanners follow links);
  # POST unsubscribes, as does the RFC 8058 List-Unsubscribe-Post request mail clients send.
  get "unsubscribe/:token", to: "unsubscribes#show", as: :unsubscribe
  post "unsubscribe/:token", to: "unsubscribes#create"
  delete "unsubscribe/:token", to: "unsubscribes#destroy"
  # ActiveStorage direct uploads for the event description editor, limited to people who can create events.
  post "event_uploads", to: "event_uploads#create", as: :event_uploads

  root "home#index"

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
