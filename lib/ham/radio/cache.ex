defmodule Ham.Radio.Cache do
  @moduledoc """
  A deliberately small TTL cache for directory responses.

  The GenServer only owns the ETS table and sweeps expired rows; reads and
  writes go straight to ETS from the caller. Disabled with
  `config :ham, radio_cache: false` (as in tests).
  """
  use GenServer

  @table __MODULE__
  @sweep_every :timer.minutes(10)

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Returns the cached value for `key`, or runs `fun`. Only `{:ok, value}`
  results are cached, for `ttl_ms` milliseconds.
  """
  def fetch(key, ttl_ms, fun) when is_function(fun, 0) do
    case get(key) do
      {:ok, value} ->
        {:ok, value}

      :miss ->
        with {:ok, value} <- fun.() do
          put(key, value, ttl_ms)
          {:ok, value}
        end
    end
  end

  @doc "Reads a fresh value: `{:ok, value}` or `:miss`."
  def get(key) do
    now = now()

    with true <- enabled?(),
         [{^key, value, expires}] when expires > now <- :ets.lookup(@table, key) do
      {:ok, value}
    else
      _ -> :miss
    end
  end

  @doc "Stores a value for `ttl_ms` milliseconds."
  def put(key, value, ttl_ms) do
    if enabled?(), do: :ets.insert(@table, {key, value, now() + ttl_ms})
    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    schedule_sweep()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    now = now()
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:"=<", :"$1", now}], [true]}])
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_every)
  defp now, do: System.monotonic_time(:millisecond)

  defp enabled? do
    Application.get_env(:ham, :radio_cache, true) and :ets.whereis(@table) != :undefined
  end
end
