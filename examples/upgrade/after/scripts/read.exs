# Run with `mix run scripts/read.exs` once `mix ecto.migrate` has run: the
# records that ../before wrote with 0.3, read with 1.0. A match fails when
# one is not read as it was written.
alias Upgrade.{Comment, Post, Repo}

[post] = Post |> Repo.all() |> Repo.preload(:comments)

%Post{
  title: "Written by 0.3",
  inserted_at: ~N[2022-01-07 10:00:00],
  updated_at: ~N[2022-01-07 11:30:00],
  comments: [%Comment{body: "Read by 1.0"}]
} = post

# The foreign key that 0.3 stored, converted when the repository started.
{:error, %{errors: [post_id: {"does not exist", _}]}} =
  %Comment{}
  |> Comment.changeset(%{body: "Orphan", post_id: post.id + 1})
  |> Repo.insert()

# The ids go on from those 0.3 gave.
next = post.id + 1
%Post{id: ^next} = Repo.insert!(%Post{title: "Written by 1.0"})

IO.puts("The records of 0.3 are read by 1.0.")
