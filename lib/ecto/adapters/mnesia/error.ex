defmodule Ecto.Adapters.Mnesia.Error do
  @moduledoc """
  Raised when Mnesia refuses what the adapter asks of it, for a reason that is
  not an exception: a table that does not exist (`{:no_exists, table}`), a
  record of the wrong type (`{:bad_type, record}`), a node that is down…

  It is raised when a transaction of the adapter aborts, or a change of the
  schema in a migration, and when a query or a write names a table that does
  not exist. `reason` is the reason of the abort, as `:mnesia.transaction/1`
  returns it, or `{:no_exists, table}`. An exception raised inside a
  transaction is raised again as it was, not wrapped in this one.

  The name of this exception and its `reason` field are kept through 1.x
  (see "Compatibility" in `Ecto.Adapters.Mnesia`).
  """

  defexception [:reason]

  @type t :: %__MODULE__{reason: term()}

  @impl true
  def message(%__MODULE__{reason: reason}) do
    "Mnesia aborted the transaction: " <> inspect(reason)
  end
end
