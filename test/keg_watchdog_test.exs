defmodule OpenPlaatoKeg.KegWatchdogTest do
  use ExUnit.Case, async: true

  alias OpenPlaatoKeg.KegWatchdog

  @now ~U[2026-12-15 20:00:00Z]

  defp ago(seconds), do: @now |> DateTime.add(-seconds) |> DateTime.to_iso8601()

  defp run(state, kegs, connected, now \\ @now), do: KegWatchdog.evaluate(state, kegs, MapSet.new(connected), now)

  test "kegs seen shortly before startup are watched; long-gone or never-seen kegs are not" do
    state = KegWatchdog.initial_state([{"recent", ago(120)}, {"old", ago(86_400)}, {"never", nil}], @now)
    assert state.watched == MapSet.new(["recent"])
  end

  test "a watched keg that stays away for 5 minutes is reported offline once" do
    state = KegWatchdog.initial_state([{"k", ago(60)}], @now)

    # Disconnected, but seen 4 minutes ago: not yet
    assert {state, []} = run(state, [{"k", ago(240)}], [])
    # 6 minutes: offline
    assert {state, [{:offline, "k"}]} = run(state, [{"k", ago(360)}], [])
    # Still away: no repeat
    assert {state, []} = run(state, [{"k", ago(900)}], [])
    # Connected again: back online, once
    assert {state, [{:online, "k"}]} = run(state, [{"k", ago(5)}], ["k"])
    assert {_state, []} = run(state, [{"k", ago(5)}], ["k"])
  end

  test "a keg switched off before the server started never raises an alarm" do
    state = KegWatchdog.initial_state([{"off", ago(3 * 86_400)}], @now)
    assert {_state, []} = run(state, [{"off", ago(3 * 86_400)}], [])
  end

  test "a keg that connects after startup is watched from then on" do
    state = KegWatchdog.initial_state([{"later", nil}], @now)
    assert {state, []} = run(state, [{"later", ago(1)}], ["later"])
    later = DateTime.add(@now, 600)
    assert {_state, [{:offline, "later"}]} = run(state, [{"later", ago(1)}], [], later)
  end

  test "a short reconnect within 5 minutes stays silent" do
    state = KegWatchdog.initial_state([{"k", ago(10)}], @now)
    assert {state, []} = run(state, [{"k", ago(30)}], [])
    assert {_state, []} = run(state, [{"k", ago(1)}], ["k"])
  end
end
