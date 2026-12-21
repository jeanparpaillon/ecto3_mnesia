import Config

config :blog, ecto_repos: [Blog.Repo]

config :blog, Blog.Repo,
  # What Mnesia has no use for, such as the `null: false` of `timestamps()`:
  # :warn (the default) logs it, :ignore does not, :raise refuses the
  # migration.
  unsupported_ddl: :warn

# A directory of Mnesia for each environment, so that the tests never touch
# the records of :dev.
config :mnesia, dir: ~c"#{Path.expand("../_build/mnesia/#{config_env()}", __DIR__)}"

# The adapter logs each query at :debug.
config :logger, level: :info
