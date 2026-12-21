defmodule Upgrade.Repo do
  use Ecto.Repo,
    otp_app: :upgrade,
    adapter: Ecto.Adapters.Mnesia
end
