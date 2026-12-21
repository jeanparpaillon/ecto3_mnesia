defmodule Blog.Repo.Migrations.CreateComments do
  use Ecto.Migration

  def change do
    # Mnesia options: comments are read by post, never in the order of
    # their id, so a :set rather than the default :ordered_set.
    create table(:comments, options: [type: :set]) do
      add :body, :text
      add :post_id, references(:posts, on_delete: :delete_all)
    end

    create index(:comments, [:post_id])
  end
end
