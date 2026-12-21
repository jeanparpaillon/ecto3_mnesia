# ecto_sql is an optional dependency: without it, this module is not compiled,
# and the adapter does not declare Ecto.Adapter.Migration.
if Code.ensure_loaded?(Ecto.Adapter.Migration) do
  defmodule Ecto.Adapters.Mnesia.DDL do
    @moduledoc false
    # The commands of a migration, run on Mnesia. Never inside a transaction:
    # :mnesia.create_table/2 in one aborts with nested_transaction, which is
    # why the adapter's supports_ddl_transaction?/0 is false.

    alias Ecto.Migration.Table

    @spec execute_ddl(Ecto.Adapter.adapter_meta(), Ecto.Adapter.Migration.command(), Keyword.t()) ::
            {:ok, [{Logger.level(), Logger.message(), Logger.metadata()}]}
    def execute_ddl(meta, command, _options) do
      result = run(meta, command)

      # Ecto's cached queries hold the layout of their tables, and read the
      # old positions after it changes, without an error.
      :ets.delete_all_objects(meta.cache)

      result
    end

    # What Ecto.Migrator sends for schema_migrations; the other commands of a
    # migration are task 2.3's.
    defp run(meta, {:create_if_not_exists, %Table{} = table, subcommands} = command) do
      name = table_name(table)
      attributes = Enum.map(subcommands, &attribute!(&1, command))

      case :mnesia.create_table(name,
             attributes: attributes,
             record_name: name,
             disc_copies: meta.nodes,
             type: :ordered_set
           ) do
        {:atomic, :ok} -> wait_for_table(name, meta.timeout)
        # Whatever its layout, as in SQL.
        {:aborted, {:already_exists, ^name}} -> {:ok, []}
        {:aborted, reason} -> raise Ecto.Adapters.Mnesia.Error, reason: reason
      end
    end

    defp run(_meta, command), do: unsupported!(command)

    # ecto_sql types the name as a string, and sends an atom: table(:posts),
    # and schema_migrations from Ecto.Migrator. A table of Mnesia is an atom.
    defp table_name(%Table{name: name}) when is_atom(name), do: name
    defp table_name(%Table{name: name}) when is_binary(name), do: String.to_atom(name)

    defp attribute!({:add, column, _type, _options}, _command), do: column
    defp attribute!(_subcommand, command), do: unsupported!(command)

    defp wait_for_table(name, timeout) do
      case :mnesia.wait_for_tables([name], timeout) do
        :ok -> {:ok, []}
        other -> raise "table #{inspect(name)} created, but not loaded: #{inspect(other)}"
      end
    end

    defp unsupported!(command) do
      raise ArgumentError,
            "the migration command #{inspect(command)} is not supported by Ecto.Adapters.Mnesia"
    end
  end
end
