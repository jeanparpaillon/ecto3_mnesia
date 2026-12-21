defmodule Blog.Repo.Migrations.IndexPostsTitle do
  use Ecto.Migration

  def change do
    create index(:posts, [:title])
  end
end
