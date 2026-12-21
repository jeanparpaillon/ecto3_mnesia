import Config

config :upgrade, ecto_repos: [Upgrade.Repo]

# The directory of Mnesia that the application had on 0.3, as ../before
# left it.
config :mnesia, dir: ~c"#{Path.expand("../../mnesia", __DIR__)}"

config :logger, level: :info
