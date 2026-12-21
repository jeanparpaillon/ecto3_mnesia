defmodule Upgrade.Post do
  @moduledoc false
  use Ecto.Schema

  schema "posts" do
    field(:title, :string)
    has_many(:comments, Upgrade.Comment)

    timestamps()
  end
end
