import Config

config :blog, ecto_repos: [Blog.Repo]

config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn

# One directory for every environment: `mix ecto.migrate` runs in :dev, and
# `mix test`, in :test, reads the tables it made.
config :mnesia, dir: ~c"#{Path.expand("../_build/mnesia", __DIR__)}"

# The adapter logs each query at :debug.
config :logger, level: :info
