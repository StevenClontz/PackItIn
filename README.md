# PackItIn
Rails app for managing a Cub Scout pack

## Stack

- Ruby on Rails 8.1, SQLite
- Tailwind CSS (`tailwindcss-rails`)
- [Devise](https://github.com/heartcombo/devise) authentication: `Family` signs in with a **username** and password (no email)
- [CanCanCan](https://github.com/CanCanCommunity/cancancan) authorization (see `app/models/ability.rb`)

## Development (GitHub Codespaces)

Open a Codespace (the default image is fine), then run `bin/setup`. It installs the system packages and gems, prepares the database, and starts the server. Pass `--skip-server` to skip starting it. After that:

```sh
bin/dev          # Rails server + Tailwind watcher on port 3000
bin/rails test   # run the test suite
```

To log in without checking email, put `DEV_LOGIN_BACKDOOR=1` in `.env` (gitignored; `bin/dev` loads it) and leave the sign-in code blank. Otherwise, read the code at `/letter_opener`. It only works in development; never set it on a server other people can reach.

Codespaces forwards port 3000; the `*.app.github.dev` host is allowed in `config/environments/development.rb`.

## Production environment

The app is set up for [Hatchbox](https://hatchbox.io), whose Caddy proxy handles HTTPS. Set these environment variables on the server.

Required:

| Variable | Purpose |
| --- | --- |
| `RAILS_ENV` | `production` |
| `APP_HOST` | The site's domain, without `https://`, e.g. `pack.example.org`. Also used for links in emails. **Without it, every page answers "Blocked host" (403)**; only the `/up` health check works. |
| `SECRET_KEY_BASE` or `RAILS_MASTER_KEY` | Signs sessions and sign-in links. Generate a `SECRET_KEY_BASE` with `bin/rails secret`, or use the master key that decrypts `config/credentials.yml.enc`. Keep it the same between deploys: changing it signs everyone out. |
| `MAIL_FROM` | The sender of all mail, e.g. `Pack 123 <no-reply@pack.example.org>`. Your mail provider must allow this address. |
| `RESEND_API_KEY`, or `SMTP_ADDRESS`, `SMTP_USERNAME` and `SMTP_PASSWORD` | How mail is sent: [Resend](https://resend.com) (used if both are set) or any SMTP provider. Without either, sign-in codes and password resets are never delivered. The SMTP login can be in credentials instead (`smtp: user_name:`, `password:`). |

Optional:

| Variable | Purpose |
| --- | --- |
| `APP_HOSTS` | Other domains the site answers on, comma-separated, e.g. its `*.hatchboxapp.com` address. |
| `APP_NAME` | The name shown on the site and in emails (default `Pack It In`). |
| `MAIL_REPLY_TO` | Where replies to the app's mail go. |
| `SMTP_PORT` | Default `587`. |
| `STRIPE_PRIVATE_KEY`, `STRIPE_PUBLIC_KEY`, `STRIPE_SIGNING_SECRET` | Online payments, which aren't offered without the private key. In Stripe, add a webhook to `https://<APP_HOST>/pay/webhooks/stripe` for `checkout.session.completed` and `checkout.session.async_payment_failed`; its signing secret is `STRIPE_SIGNING_SECRET`. |
| `EMBED_DOMAIN` | The domain whose sites may show the events list in an iframe (see below). Default: the last two parts of `APP_HOST`, e.g. `example.org` for `pack.example.org`. Set it when that's wrong, e.g. `example.co.uk`. |
| `SOLID_QUEUE_IN_PUMA` | Set to `1` to run background jobs inside the web server. Otherwise run `bin/jobs` as a separate process: **mail and event reminders are only sent while jobs are running**. |

### Embedding the events list

`/events/embed` is the events list without the site's navigation or admin controls, for showing on the pack's main website. Any site on `EMBED_DOMAIN` (the domain itself and its subdomains, over HTTPS) and any Google Sites page may frame it; other sites can't. In Google Sites, use **Insert → Embed → By URL** with the `/events/embed` address. Links in it open in a new tab.

```html
<iframe src="https://pack.example.org/events/embed" title="Pack events" style="width: 100%; height: 800px; border: 0"></iframe>
```

### Data

Everything the app stores is in `storage/`: the SQLite databases (`production*.sqlite3`) and all uploaded files. It must persist between deploys, and it is what to back up.
