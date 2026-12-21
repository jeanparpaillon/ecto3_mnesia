defmodule Upgrade.Repo.Migrations.CreatePosts do
  use Ecto.Migration

  def change do
    # `mix mnesia.migrate` of 0.3 made the table: it stays as it is, its
    # records included.
    create_if_not_exists table(:posts) do
      add :title, :string

      timestamps()
    end
  end
end
