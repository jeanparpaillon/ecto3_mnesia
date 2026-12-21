# Run with `mix run scripts/insert_posts.exs` before the migration that
# publishes posts (20261221000004), so that it runs on a table that holds
# records; scripts/published.exs reads them after it.
#
# The posts are written as the application wrote them before that
# migration: Blog.Post has a field the table does not have yet, which the
# adapter refuses.
defmodule Blog.PostBeforePublished do
  use Ecto.Schema

  schema "posts" do
    field(:title, :string)
    field(:body, :string)

    timestamps()
  end
end

for title <- ["Before", "Published?"] do
  Blog.Repo.insert!(struct(Blog.PostBeforePublished, title: title))
end

# Mnesia logs a write to disc a moment after it commits, and `mix run`
# halts the VM as soon as the script returns: without this, the posts
# would not be there for the next VM.
:mnesia.sync_log()

IO.puts("Two posts inserted.")
