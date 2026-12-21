defmodule Ecto.Adapters.Mnesia.Error do
  @moduledoc """
  Raised when Mnesia aborts a transaction of the adapter for a reason that is
  not an exception: a table that does not exist (`{:no_exists, table}`), a
  record of the wrong type (`{:bad_type, record}`), a node that is down…

  `reason` is the reason of the abort, as `:mnesia.transaction/1` returns it.
  An exception raised inside a transaction is raised again as it was, not
  wrapped in this one.

  The name of this exception and its `reason` field are kept through 1.x.
  """

  defexception [:reason]

  @type t :: %__MODULE__{reason: term()}

  @impl true
  def message(%__MODULE__{reason: reason}) do
    "Mnesia aborted the transaction: " <> inspect(reason)
  end
end
