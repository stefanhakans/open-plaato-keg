defmodule OpenPlaatoKeg.KegHistoryTest do
  # Uses DETS/ETS tables and registries: not async.
  use ExUnit.Case

  alias OpenPlaatoKeg.KegDataProcessor
  alias OpenPlaatoKeg.Models.{DataLog, KegData}

  setup do
    dir = Path.join(System.tmp_dir!(), "opk_history_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    for table <- [:keg_data, :airlock_data, :data_log] do
      :dets.close(table)
      {:ok, _} = :dets.open_file(table, file: String.to_charlist(Path.join(dir, "#{table}.dets")))
    end

    if :ets.whereis(:data_log_throttle) != :undefined, do: :ets.delete(:data_log_throttle)
    DataLog.init_throttle()
    start_supervised!({Registry, keys: :duplicate, name: OpenPlaatoKeg.WebSocketConnectionRegistry})

    on_exit(fn ->
      for table <- [:keg_data, :airlock_data, :data_log], do: :dets.close(table)
      if :ets.whereis(:data_log_throttle) != :undefined, do: :ets.delete(:data_log_throttle)
      File.rm_rf!(dir)
    end)
  end

  # A Blynk "hardware write" frame: pin `pin` = `value`.
  defp packet(pin, value) do
    body = "vw\0#{pin}\0#{value}"
    <<20, 0, 1, byte_size(body)::16>> <> body
  end

  test "a history entry holds the latest known values, not just the triggering packet's" do
    # The keg reported these earlier, each in a packet of its own.
    KegData.publish("k1", id: "k1", amount_left: "9.500", keg_temperature: "4.000", wifi_signal_strength: "55")

    # The entry is triggered by a packet that carries only is_pouring (pin 49).
    state = %{id: "k1", device_type: :keg}
    assert {:noreply, _} = KegDataProcessor.handle_cast({:keg_data, packet(49, "0")}, state)

    assert [entry] = DataLog.get(:keg, "k1", 0, System.system_time(:second) + 60)
    assert %{"amount_left" => "9.500", "keg_temperature" => "4.000", "wifi_signal_strength" => "55", "is_pouring" => "0"} = entry
  end

  test "values the keg never reported are left out" do
    KegData.publish("k2", id: "k2", amount_left: "9.0")
    assert {:noreply, _} = KegDataProcessor.handle_cast({:keg_data, packet(49, "0")}, %{id: "k2", device_type: :keg})

    assert [entry] = DataLog.get(:keg, "k2", 0, System.system_time(:second) + 60)
    refute Map.has_key?(entry, "wifi_signal_strength")
    refute Map.has_key?(entry, "keg_temperature")
  end
end
