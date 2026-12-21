defmodule Blog.Repo.Migrations.PublishPosts do
  use Ecto.Migration

  def change do
    # On a table that holds posts: each one is rewritten, published: false.
    alter table(:posts) do
      add :published, :boolean, default: false
    end

    # Titles become unique. The unique index takes the name of the index of
    # the third migration, which goes first; creating it checks the posts
    # already there.
    drop index(:posts, [:title])
    create unique_index(:posts, [:title])
  end
end
