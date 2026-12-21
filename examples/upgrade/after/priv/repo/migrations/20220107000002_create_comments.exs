defmodule Upgrade.Repo.Migrations.CreateComments do
  use Ecto.Migration

  def change do
    # The foreign key that 0.3 stored is converted when the repository
    # starts; `references/2` declares it for a database made from scratch.
    create_if_not_exists table(:comments) do
      add :body, :string
      add :post_id, references(:posts)
    end
  end
end
