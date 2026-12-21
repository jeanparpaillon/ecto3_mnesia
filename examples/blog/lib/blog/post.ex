defmodule Blog.Post do
  @moduledoc false
  use Ecto.Schema

  import Ecto.Changeset

  schema "posts" do
    field(:title, :string)
    field(:body, :string)
    has_many(:comments, Blog.Comment)

    timestamps()
  end

  def changeset(post, params) do
    post
    |> cast(params, [:title, :body])
    |> validate_required([:title])
  end
end
