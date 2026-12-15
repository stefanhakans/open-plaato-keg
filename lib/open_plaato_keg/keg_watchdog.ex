defmodule OpenPlaatoKeg.KegWatchdog do
  @moduledoc """
  Notices kegs that stop sending data, for "keg offline" notifications.

  Every 30 seconds it compares each keg's connection and `last_seen` (written
  by KegDataProcessor, heartbeats included). A keg that is not connected and
  hasn't been seen for 5 minutes is reported offline once; when it connects
  again it is reported back online.

  Only kegs that were online — seen within 10 minutes before the server
  started, or connected since — are watched, so a keg that is deliberately
  switched off doesn't raise an alarm after every restart.
  """
  use GenServer

  alias OpenPlaatoKeg.Models.KegData
  alias OpenPlaatoKeg.Notifications

  @check_every_ms 30_000
  # Connection times per keg, for "connections in the last 24 h" (Wi-Fi health).
  @connects_table :keg_connects
  @connects_window_s 24 * 60 * 60
  @offline_after_s 5 * 60
  @recent_at_start_s 10 * 60

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Records that a keg (re)connected; called by KegConnectionHandler."
  def record_connect(keg_id, now \\ System.system_time(:second)) do
    :ets.insert(@connects_table, {keg_id, now})
    :ok
  rescue
    # Watchdog not running (e.g. in tests): nothing to record into.
    ArgumentError -> :ok
  end

  @doc "How many times each keg connected in the last 24 hours: %{id => count}."
  def connects_last_24h(now \\ System.system_time(:second)) do
    since = now - @connects_window_s

    @connects_table
    |> :ets.tab2list()
    |> Enum.filter(fn {_id, ts} -> ts >= since end)
    |> Enum.frequencies_by(fn {id, _ts} -> id end)
  rescue
    ArgumentError -> %{}
  end

  @impl true
  def init(:ok) do
    :ets.new(@connects_table, [:duplicate_bag, :public, :named_table, write_concurrency: true])
    schedule()
    {:ok, initial_state(kegs_last_seen(), DateTime.utc_now())}
  end

  @impl true
  def handle_info(:check, state) do
    prune_connects()

    {state, events} = evaluate(state, kegs_last_seen(), connected_ids(), DateTime.utc_now())

    Enum.each(events, fn
      {:offline, id} -> Notifications.keg_offline(id)
      {:online, id} -> Notifications.keg_online(id)
    end)

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :check, @check_every_ms)

  defp prune_connects do
    since = System.system_time(:second) - @connects_window_s
    :ets.select_delete(@connects_table, [{{:_, :"$1"}, [{:<, :"$1", since}], [true]}])
  end

  defp kegs_last_seen do
    Enum.map(KegData.devices(), fn id -> {id, KegData.get(id)[:last_seen]} end)
  end

  defp connected_ids do
    OpenPlaatoKeg.KegSocketRegistry
    |> Registry.select([{{:"$1", :_, :_}, [], [:"$1"]}])
    |> MapSet.new()
  end

  # ── Pure decision logic ──────────────────────────────────────────────

  @doc "Kegs seen shortly before startup are expected to come back and are watched."
  def initial_state(kegs, now) do
    watched = for {id, last_seen} <- kegs, seen_within?(last_seen, now, @recent_at_start_s), into: MapSet.new(), do: id
    %{watched: watched, offline: MapSet.new()}
  end

  @doc """
  `kegs` is `[{id, last_seen_iso8601 | nil}]`, `connected` a set of ids.
  Returns `{state, [{:offline, id} | {:online, id}]}`.
  """
  def evaluate(state, kegs, connected, now) do
    {state, events} =
      Enum.reduce(kegs, {state, []}, fn {id, last_seen}, {st, events} ->
        cond do
          MapSet.member?(connected, id) ->
            st = %{st | watched: MapSet.put(st.watched, id)}

            if MapSet.member?(st.offline, id),
              do: {%{st | offline: MapSet.delete(st.offline, id)}, [{:online, id} | events]},
              else: {st, events}

          MapSet.member?(st.watched, id) and not MapSet.member?(st.offline, id) and
              not seen_within?(last_seen, now, @offline_after_s) ->
            {%{st | offline: MapSet.put(st.offline, id)}, [{:offline, id} | events]}

          true ->
            {st, events}
        end
      end)

    {state, Enum.reverse(events)}
  end

  defp seen_within?(last_seen, now, seconds) when is_binary(last_seen) do
    case DateTime.from_iso8601(last_seen) do
      {:ok, seen, _offset} -> DateTime.diff(now, seen) <= seconds
      _ -> false
    end
  end

  defp seen_within?(_last_seen, _now, _seconds), do: false
end
