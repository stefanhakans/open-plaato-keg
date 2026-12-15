defmodule OpenPlaatoKeg.QrAndWifiTest do
  # Uses the keg tables, registries and the watchdog: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.KegWatchdog
  alias OpenPlaatoKeg.Models.KegData

  setup do
    dir = Path.join(System.tmp_dir!(), "opk_qr_wifi_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    for table <- [:keg_data, :airlock_data] do
      :dets.close(table)
      {:ok, _} = :dets.open_file(table, file: String.to_charlist(Path.join(dir, "#{table}.dets")))
    end

    start_supervised!({Registry, keys: :unique, name: OpenPlaatoKeg.KegSocketRegistry})

    on_exit(fn ->
      for table <- [:keg_data, :airlock_data], do: :dets.close(table)
      File.rm_rf!(dir)
    end)
  end

  defp call(conn), do: HttpRouter.call(conn, HttpRouter.init([]))

  describe "QR code" do
    test "an http(s) address becomes an SVG QR code" do
      conn = call(conn(:get, "/api/qr.svg?text=" <> URI.encode_www_form("http://192.168.68.114:8085/taplist.html")))

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") == ["image/svg+xml"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert conn.resp_body =~ "<svg"
    end

    test "anything else is refused" do
      for text <- ["", "javascript:alert(1)", "hello", ~s(http://x/"><script>), "http://x/" <> String.duplicate("a", 400)] do
        assert call(conn(:get, "/api/qr.svg?text=" <> URI.encode_www_form(text))).status == 400, inspect(text)
      end
    end

    test "the server lists its network addresses (no loopback)" do
      Application.put_env(:open_plaato_keg, :http_listener, port: 8085)
      conn = call(conn(:get, "/api/server/addresses"))
      assert %{"addresses" => addresses} = Poison.decode!(conn.resp_body)
      assert Enum.all?(addresses, &(&1 =~ ~r{\Ahttp://\d+\.\d+\.\d+\.\d+:8085\z}))
      refute "http://127.0.0.1:8085" in addresses
    end
  end

  describe "Wi-Fi" do
    test "status shows each keg's signal and its connections in the last 24 h" do
      start_supervised!(KegWatchdog)
      KegData.publish("k1", id: "k1", wifi_signal_strength: "40", last_seen: "2026-12-15T20:00:00Z")

      now = System.system_time(:second)
      KegWatchdog.record_connect("k1", now - 25 * 60 * 60)
      for _ <- 1..3, do: KegWatchdog.record_connect("k1", now - 60)

      [status] = call(conn(:get, "/api/kegs/status")).resp_body |> Poison.decode!()
      assert %{"id" => "k1", "wifi_signal_strength" => "40", "connections_24h" => 3} = status
    end

    test "recording a connection without the watchdog running is harmless" do
      assert KegWatchdog.record_connect("k1") == :ok
      assert KegWatchdog.connects_last_24h() == %{}
    end

    test "the history CSV includes the Wi-Fi signal" do
      csv = OpenPlaatoKeg.Models.DataLog.to_csv(:keg, [%{"timestamp" => 1, "wifi_signal_strength" => "40"}])
      assert csv =~ "wifi_signal_strength"
      assert csv =~ ",40"
    end
  end
end
