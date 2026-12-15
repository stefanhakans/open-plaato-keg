defmodule OpenPlaatoKeg.KegSettingsValidationTest do
  # Mutates the keg_data table and starts the keg socket registry: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.KegData

  @keg "e737614dcd1d1d596bd8669467ae869b"

  setup do
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_settings_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    for table <- [:keg_data, :airlock_data] do
      :dets.close(table)
      {:ok, _} = :dets.open_file(table, file: String.to_charlist(Path.join(dir, "#{table}.dets")))
    end

    # No keg is connected in tests, so commands answer 503 "not_connected".
    start_supervised!({Registry, keys: :unique, name: OpenPlaatoKeg.KegSocketRegistry})

    on_exit(fn ->
      for table <- [:keg_data, :airlock_data], do: :dets.close(table)
      File.rm_rf!(dir)
    end)
  end

  defp post(endpoint, value) do
    conn = conn(:post, "/api/kegs/#{@keg}/#{endpoint}", %{"value" => value}) |> HttpRouter.call(HttpRouter.init([]))
    {conn.status, Poison.decode!(conn.resp_body)}
  end

  test "numeric settings accept a decimal comma and store a decimal point" do
    assert {503, %{"error" => _}} = post("temperature-offset", "-1,5")
    assert KegData.get(@keg)[:temperature_offset] == "-1.5"

    assert {503, _} = post("empty-keg-weight", " 4,7 ")
    assert KegData.get(@keg)[:empty_keg_weight] == "4.7"

    assert {503, _} = post("max-keg-volume", 19)
  end

  test "invalid numbers are refused, and not stored" do
    for endpoint <- ["temperature-offset", "empty-keg-weight", "max-keg-volume", "calibrate-known-weight"],
        value <- ["abc", "", "4.5kg", nil, %{"x" => 1}, [1]] do
      assert {400, %{"error" => "invalid_value"}} = post(endpoint, value), "#{endpoint} #{inspect(value)}"
    end

    assert KegData.get(@keg)[:temperature_offset] == nil
    assert KegData.get(@keg)[:empty_keg_weight] == nil
  end

  test "sensitivity only takes the four known levels" do
    for level <- ["1", 4, "high", "very_low"], do: assert({503, _} = post("sensitivity", level))
    for level <- ["0", "5", 9, "max", "", nil], do: assert({400, %{"error" => "invalid_value"}} = post("sensitivity", level))
  end
end
