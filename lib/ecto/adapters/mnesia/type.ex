defmodule Ecto.Adapters.Mnesia.Type do
  @moduledoc false

  # Since Ecto 3.11, loaders and dumpers are called with nil too: each type
  # passes it through, as a column with no value.
  def dump_datetime(nil, _precision), do: {:ok, nil}

  def dump_datetime(%DateTime{} = dt, precision) do
    {:ok, DateTime.to_unix(dt, precision)}
  end

  def dump_datetime(_, _), do: :error

  def dump_naive_datetime(nil, _precision), do: {:ok, nil}

  def dump_naive_datetime(%NaiveDateTime{} = dt, precision) do
    {:ok, dt |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(precision)}
  rescue
    _ ->
      :error
  end

  def dump_naive_datetime(_, _), do: :error

  def dump_date(nil), do: {:ok, nil}

  def dump_date(%Date{} = d) do
    {:ok, to_gregorian_days(d)}
  end

  def dump_date(_), do: :error

  def dump_time(nil), do: {:ok, nil}

  def dump_time(%Time{} = t) do
    {sec, _usec} = to_seconds_after_midnight(t)
    {:ok, sec}
  end

  def dump_time(_), do: :error

  def dump_time_usec(nil), do: {:ok, nil}

  def dump_time_usec(%Time{} = t) do
    {sec, usec} = to_seconds_after_midnight(t)
    {:ok, sec * 1_000_000 + usec}
  end

  def dump_time_usec(_), do: :error

  def load_datetime(i, precision) when is_integer(i) do
    {:ok, DateTime.from_unix!(i, precision)}
  end

  def load_datetime(nil, _precision), do: {:ok, nil}
  def load_datetime(_, _), do: :error

  def load_naive_datetime(i, precision) when is_integer(i) do
    {:ok, i |> DateTime.from_unix!(precision) |> DateTime.to_naive()}
  end

  def load_naive_datetime(nil, _precision), do: {:ok, nil}
  def load_naive_datetime(_, _), do: :error

  def load_date(i) when is_integer(i) do
    {:ok, from_gregorian_days(i)}
  end

  def load_date(nil), do: {:ok, nil}
  def load_date(_), do: :error

  def load_time(i) when is_integer(i) do
    {:ok, from_seconds_after_midnight(i)}
  end

  def load_time(nil), do: {:ok, nil}
  def load_time(_), do: :error

  def load_time_usec(i) when is_integer(i) do
    sec = div(i, 1_000_000)
    usec = i - sec * 1_000_000

    {:ok, from_seconds_after_midnight(sec, {usec, 6})}
  end

  def load_time_usec(nil), do: {:ok, nil}
  def load_time_usec(_), do: :error

  defdelegate to_seconds_after_midnight(t), to: Time
  defdelegate from_seconds_after_midnight(t), to: Time
  defdelegate from_seconds_after_midnight(t, usec), to: Time
  defdelegate from_seconds_after_midnight(t, usec, calendar), to: Time

  defdelegate to_gregorian_days(date), to: Date
  defdelegate from_gregorian_days(date), to: Date
  defdelegate from_gregorian_days(date, calendar), to: Date
end
