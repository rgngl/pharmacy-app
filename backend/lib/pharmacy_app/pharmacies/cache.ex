defmodule PharmacyApp.Pharmacies.Cache do
  @moduledoc """
  Default cache backend for geocode results: a public ETS table with a
  GenServer that sweeps expired entries. Safe to start as a supervised
  child. Nearby results are never cached here — distance, filtering, and
  sorting are origin-dependent — so the only key is `geocode_key/2`.
  Expiry uses `System.monotonic_time(:millisecond)` so entries do not
  survive wall-clock changes.
  """
  use GenServer

  @table :pharmacy_cache
  @ttl :timer.seconds(60)
  @sweep_interval Application.compile_env(
                    :pharmacy_app,
                    :cache_sweep_interval,
                    :timer.seconds(10)
                  )

  @typedoc "Address + language cache key."
  @type key :: {String.t(), String.t() | nil}

  @typedoc "Cached value (a resolved geocode map)."
  @type value :: term()

  def child_spec(_arg) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, []}}
  end

  def start_link do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @doc """
  Key for an address → coordinates lookup: the address normalized
  (trimmed, lowercased, whitespace collapsed) plus the language tag, so
  "  Hauptstr. 5  " and "hauptstr. 5" share an entry but locales don't.
  """
  @spec geocode_key(String.t(), String.t() | nil) :: key()
  def geocode_key(address, language \\ nil) when is_binary(address) do
    {normalize(address), language}
  end

  defp normalize(address) do
    address
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/\s+/, " ")
  end

  @spec get(key()) :: {:ok, value()} | :miss
  def get(key) do
    case :ets.lookup(@table, key) do
      [{^key, value, expires_at}] ->
        if expires_at > now_ms(), do: {:ok, value}, else: :miss

      [] ->
        :miss
    end
  rescue
    ArgumentError -> :miss
  end

  @spec put(key(), value(), pos_integer()) :: :ok
  def put(key, value, ttl \\ @ttl) do
    :ets.insert(@table, {key, value, now_ms() + ttl})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @impl GenServer
  def init(_state) do
    :ets.new(@table, [:named_table, :public, read_concurrency: true])
    Process.send_after(self(), :sweep, @sweep_interval)
    {:ok, []}
  end

  @impl GenServer
  def handle_info(:sweep, state) do
    now = now_ms()
    :ets.select_delete(@table, [{{:"$1", :"$2", :"$3"}, [{:<, :"$3", now}], [true]}])
    Process.send_after(self(), :sweep, @sweep_interval)
    {:noreply, state}
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
