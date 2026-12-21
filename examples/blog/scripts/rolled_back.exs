# Run with `mix run scripts/rolled_back.exs` after `mix ecto.rollback --all`:
# what is left is the adapter's own, and it holds nothing of the dropped
# tables.
expected = [:mnesia_constraints, :mnesia_id_seq, :schema_migrations]
tables = Enum.sort(:mnesia.system_info(:tables) -- [:schema])

if tables != expected do
  Mix.raise("left after the rollback: #{inspect(tables)}, expected #{inspect(expected)}")
end

for table <- [:mnesia_constraints, :mnesia_id_seq, :schema_migrations] do
  case :mnesia.table_info(table, :size) do
    0 -> :ok
    size -> Mix.raise("#{table} holds #{size} rows after the rollback")
  end
end

IO.puts("Only the adapter's tables are left, empty.")
