defmodule Blog.Post do
  @moduledoc false
  use Ecto.Schema

  import Ecto.Changeset

  schema "posts" do
    field(:title, :string)
    field(:body, :string)
    field(:published, :boolean, default: false)
    has_many(:comments, Blog.Comment)

    timestamps()
  end

  def changeset(post, params) do
    post
    |> cast(params, [:title, :body, :published])
    |> validate_required([:title])
    |> unique_constraint(:title)
  end
end
