defmodule Blog.Comment do
  @moduledoc false
  use Ecto.Schema

  import Ecto.Changeset

  schema "comments" do
    field(:body, :string)
    belongs_to(:post, Blog.Post)
  end

  def changeset(comment, params) do
    comment
    |> cast(params, [:body, :post_id])
    |> validate_required([:body, :post_id])
    |> foreign_key_constraint(:post_id)
  end
end
