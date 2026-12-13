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

Codespaces forwards port 3000; the `*.app.github.dev` host is allowed in `config/environments/development.rb`.
