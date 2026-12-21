import Config

config :upgrade, ecto_repos: [Upgrade.Repo]

# The tables that `mix mnesia.migrate` creates, on disc.
config :upgrade, ecto_migrations: [schemas: [Upgrade.Post, Upgrade.Comment]]

# The directory of Mnesia, which the application keeps when it moves to
# 1.0: ../after reads the same.
config :mnesia, dir: ~c"#{Path.expand("../../mnesia", __DIR__)}"

config :logger, level: :info
