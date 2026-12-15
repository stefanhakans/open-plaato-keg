defmodule OpenPlaatoKeg.NotificationsTest do
  # Mutates application env, DETS tables and the WebSocket registry: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.BeerDB
  alias OpenPlaatoKeg.Models.KegData
  alias OpenPlaatoKeg.Notifications

  @keg "e737614dcd1d1d596bd8669467ae869b"
  @pour %{volume: 0.33, volume_text: "0.33 L"}

  setup do
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_notify_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    previous_db = Application.get_env(:open_plaato_keg, :db)
    previous_config = Application.get_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :db, file_path: Path.join(dir, "keg_data.bin"))
    Application.delete_env(:open_plaato_keg, :app_config)

    for table <- [:keg_data, :airlock_data, :beer_db] do
      :dets.close(table)
      {:ok, _} = :dets.open_file(table, file: String.to_charlist(Path.join(dir, "#{table}.dets")))
    end

    # Stand in for a browser: receive what the server pushes over the WebSocket.
    start_supervised!({Registry, keys: :duplicate, name: OpenPlaatoKeg.WebSocketConnectionRegistry})
    Registry.register(OpenPlaatoKeg.WebSocketConnectionRegistry, "websocket_clients", nil)

    on_exit(fn ->
      for table <- [:keg_data, :airlock_data, :beer_db], do: :dets.close(table)
      if previous_db, do: Application.put_env(:open_plaato_keg, :db, previous_db)
      if previous_config, do: Application.put_env(:open_plaato_keg, :app_config, previous_config),
        else: Application.delete_env(:open_plaato_keg, :app_config)
      File.rm_rf!(dir)
    end)
  end

  defp call(method, path, params \\ %{}, same_origin \\ true) do
    conn = conn(method, path, params)
    conn = if same_origin, do: put_req_header(conn, "x-requested-with", "open-plaato-keg"), else: conn
    conn = HttpRouter.call(conn, HttpRouter.init([]))
    {conn.status, Poison.decode!(conn.resp_body)}
  end

  defp received_notification do
    assert_receive {:broadcast, message}
    %{"type" => "notification", "notification" => notification} = decoded = Poison.decode!(message)
    refute Map.has_key?(decoded, "id"), "a top-level id would make the Kegs page treat it as keg data"
    notification
  end

  describe "settings" do
    test "every kind is off by default" do
      assert {200, %{"last_pour" => false, "keg_offline" => false, "update_available" => true}} = call(:get, "/api/config/notifications")
    end

    test "can be turned on and off; unknown kinds and non-boolean values are ignored" do
      assert {200, %{"last_pour" => true}} =
               call(:post, "/api/config/notifications", %{"last_pour" => true, "evil" => true})

      assert Notifications.settings() == %{"last_pour" => true, "keg_offline" => false, "update_available" => true}

      assert {200, %{"last_pour" => true}} = call(:post, "/api/config/notifications", %{"last_pour" => "false"})
      assert {200, %{"last_pour" => false}} = call(:post, "/api/config/notifications", %{"last_pour" => false})
    end

    test "changes without the same-origin header are refused" do
      assert {403, _} = call(:post, "/api/config/notifications", %{"last_pour" => true}, false)
      assert {403, _} = call(:post, "/api/notifications/test", %{}, false)
      assert Notifications.settings() == %{"last_pour" => false, "keg_offline" => false, "update_available" => true}
      refute_received {:broadcast, _}
    end
  end

  describe "last pour" do
    test "nothing is sent while the setting is off" do
      Notifications.last_pour(@keg, @pour)
      refute_received {:broadcast, _}
    end

    test "names the beer and the tap linked to the keg" do
      Notifications.update_settings(%{"last_pour" => true})
      KegData.publish(@keg, id: @keg, my_label: "Left scale")
      BeerDB.put_tap("t1", %{tap_number: 2, tap_name: "Keezer left", name: "Nessie", keg_id: @keg})

      Notifications.last_pour(@keg, @pour)

      assert %{"kind" => "last_pour", "keg_id" => @keg, "text" => "0.33 L of Nessie poured from Keezer left."} =
               received_notification()
    end

    test "falls back to the tap number, then the keg's label" do
      Notifications.update_settings(%{"last_pour" => true})
      KegData.publish(@keg, id: @keg, my_label: "Left scale")

      Notifications.last_pour(@keg, @pour)
      assert %{"text" => "0.33 L poured from Left scale."} = received_notification()

      BeerDB.put_tap("t1", %{tap_number: 3, tap_name: "", name: "Stout", keg_id: @keg})
      Notifications.last_pour(@keg, @pour)
      assert %{"text" => "0.33 L of Stout poured from Tap 3."} = received_notification()
    end

    test "a keg in CO2 mode doesn't notify" do
      Notifications.update_settings(%{"last_pour" => true})
      KegData.publish(@keg, id: @keg, keg_mode_c02_beer: "2")

      Notifications.last_pour(@keg, @pour)
      refute_received {:broadcast, _}
    end
  end

  describe "keg offline" do
    test "nothing is sent while the setting is off" do
      Notifications.keg_offline(@keg)
      Notifications.keg_online(@keg)
      refute_received {:broadcast, _}
    end

    test "names the keg with its tap and beer, offline and back online" do
      Notifications.update_settings(%{"keg_offline" => true})
      KegData.publish(@keg, id: @keg, my_label: "Plaato New")
      BeerDB.put_tap("t1", %{tap_number: 1, tap_name: "Left", name: "Nessie", keg_id: @keg})

      Notifications.keg_offline(@keg)
      assert %{"kind" => "keg_offline", "text" => "Plaato New (Left: Nessie) has sent no data for 5 minutes." <> _} =
               received_notification()

      Notifications.keg_online(@keg)
      assert %{"kind" => "keg_online", "text" => "Plaato New (Left: Nessie) is connected again."} = received_notification()
    end

    test "falls back to the tap, or to a generic name" do
      Notifications.update_settings(%{"keg_offline" => true})

      Notifications.keg_offline(@keg)
      assert %{"text" => "A keg has sent no data" <> _} = received_notification()

      BeerDB.put_tap("t1", %{tap_number: 2, tap_name: "", name: "Stout", keg_id: @keg})
      Notifications.keg_online(@keg)
      assert %{"text" => "Tap 2: Stout is connected again."} = received_notification()
    end
  end

  test "the test button sends a sample notification, even with every kind off" do
    assert {200, %{"status" => "ok"}} = call(:post, "/api/notifications/test")
    assert %{"kind" => "test", "title" => "Cheers! 🍺"} = received_notification()
  end
end
