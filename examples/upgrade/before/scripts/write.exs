# Run with `mix run scripts/write.exs` once `mix mnesia.migrate` has made
# the tables: the records of the application on 0.3, which ../after reads
# on 1.0. A match fails when 0.3 does not do what it did.
alias Ecto.Adapters.Mnesia.Migration
alias Upgrade.{Comment, Post, Repo}

# 0.3 stored the foreign keys an application declared, in its table
# mnesia_constraints.
:ok = Migration.references(Comment, :post)

post =
  Repo.insert!(%Post{
    title: "Written by 0.3",
    inserted_at: ~N[2022-01-07 10:00:00],
    updated_at: ~N[2022-01-07 11:30:00]
  })

Repo.insert!(%Comment{body: "Read by 1.0", post_id: post.id})

{:error, %{errors: [post_id: {"does not exist", _}]}} =
  %Comment{}
  |> Comment.changeset(%{body: "Orphan", post_id: post.id + 1})
  |> Repo.insert()

# `mix run` halts the VM as soon as the script returns, before Mnesia has
# logged the writes to disc.
:mnesia.sync_log()

IO.puts("A post and its comment written by 0.3.")
