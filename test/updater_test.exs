defmodule OpenPlaatoKeg.UpdaterTest do
  # Mutates application env, environment variables and the database folder: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.{AppConfig, Backup, HttpRouter, Updater}

  @tables [:beer_db, :beverages, :keg_data, :airlock_data]

  setup do
    {:ok, _} = Application.ensure_all_started(:req)
    dir = Path.join(System.tmp_dir!(), "opk_updater_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "tap-handles"))

    previous_db = Application.get_env(:open_plaato_keg, :db)
    previous_config = Application.get_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :db, file_path: Path.join(dir, "keg_data.bin"))
    Application.delete_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :watchtower_req_options, plug: {Req.Test, __MODULE__})

    for t <- @tables do
      :dets.close(t)
      {:ok, _} = :dets.open_file(t, file: String.to_charlist(Path.join(dir, "#{t}.dets")))
    end

    for var <- ["WATCHTOWER_URL", "WATCHTOWER_TOKEN"], do: System.delete_env(var)

    on_exit(fn ->
      for t <- @tables, do: :dets.close(t)
      Application.delete_env(:open_plaato_keg, :watchtower_req_options)
      if previous_db, do: Application.put_env(:open_plaato_keg, :db, previous_db)
      if previous_config, do: Application.put_env(:open_plaato_keg, :app_config, previous_config), else: Application.delete_env(:open_plaato_keg, :app_config)
      for var <- ["WATCHTOWER_URL", "WATCHTOWER_TOKEN"], do: System.delete_env(var)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  defp backups(dir), do: Path.join([dir, "backups", "pre-update-*.json"]) |> Path.wildcard()
  defp call(conn), do: HttpRouter.call(conn, HttpRouter.init([]))
  defp post(path, params \\ %{}, same_origin \\ true) do
    conn = conn(:post, path, params)
    conn = if same_origin, do: put_req_header(conn, "x-requested-with", "open-plaato-keg"), else: conn
    conn = call(conn)
    {conn.status, Poison.decode!(conn.resp_body)}
  end

  describe "settings" do
    test "the page's settings win, then the environment, else nothing" do
      assert Updater.settings() == {"", ""}
      refute Updater.configured?()

      System.put_env("WATCHTOWER_URL", "http://watchtower:8080")
      System.put_env("WATCHTOWER_TOKEN", "env-token")
      assert Updater.settings() == {"http://watchtower:8080", "env-token"}
      assert Updater.configured?()

      AppConfig.put(:watchtower_url, "http://other:9000")
      assert Updater.settings() == {"http://other:9000", "env-token"}
    end
  end

  describe "trigger" do
    test "saves a backup, then asks Watchtower without waiting, with the token", %{dir: dir} do
      AppConfig.put(:watchtower_url, "http://watchtower:8080/")
      AppConfig.put(:watchtower_token, "secret")

      Req.Test.stub(__MODULE__, fn conn ->
        assert conn.method == "POST"
        assert conn.request_path == "/v1/update"
        assert conn.query_string == "async=true"
        assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer secret"]
        # The backup is already on disk when Watchtower is asked.
        assert length(backups(dir)) == 1
        conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{"status" => "accepted"})
      end)

      assert {:ok, name} = Updater.trigger()
      assert name =~ ~r/\Apre-update-\d{8}-\d{6}-.+\.json\z/
      assert [path] = backups(dir)
      assert Path.basename(path) == name
      assert Bitwise.band(File.stat!(path).mode, 0o077) == 0, "backup must be private"
      assert %{"format" => "open-plaato-keg-backup", "secrets_included" => false} = path |> File.read!() |> Poison.decode!()
    end

    test "errors: not configured, rejected, unreachable" do
      assert {:error, "not_configured"} = Updater.trigger()

      AppConfig.put(:watchtower_url, "ftp://nope")
      assert {:error, "not_configured"} = Updater.trigger()

      AppConfig.put(:watchtower_url, "http://watchtower:8080")
      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{}) end)
      assert {:error, "watchtower_rejected"} = Updater.trigger()

      Req.Test.stub(__MODULE__, fn conn -> Req.Test.transport_error(conn, :econnrefused) end)
      assert {:error, "watchtower_unreachable"} = Updater.trigger()
    end
  end

  describe "backups on disk" do
    test "only the newest five are kept", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "backups"))
      for i <- 1..7, do: File.write!(Path.join([dir, "backups", "pre-update-2026010#{i}-000000-old.json"]), "{}")

      assert {:ok, newest} = Backup.save_to_disk()
      remaining = dir |> backups() |> Enum.map(&Path.basename/1)
      assert length(remaining) == 5
      assert newest in remaining
      refute "pre-update-20260101-000000-old.json" in remaining
    end
  end

  describe "HTTP" do
    test "the update call is refused without the same-origin header, and does nothing", %{dir: dir} do
      AppConfig.put(:watchtower_url, "http://watchtower:8080")
      Req.Test.stub(__MODULE__, fn _conn -> flunk("Watchtower must not be called for a forged request") end)

      assert {403, %{"error" => "cross_site_request"}} = post("/api/system/update", %{}, false)
      assert backups(dir) == []
    end

    test "update: not configured, and success returns the backup name" do
      assert {400, %{"error" => "not_configured"}} = post("/api/system/update")

      AppConfig.put(:watchtower_url, "http://watchtower:8080")
      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{}) end)
      assert {200, %{"status" => "ok", "backup" => "pre-update-" <> _}} = post("/api/system/update")

      Req.Test.stub(__MODULE__, fn conn -> Req.Test.transport_error(conn, :econnrefused) end)
      assert {502, %{"error" => "watchtower_unreachable"}} = post("/api/system/update")
    end

    test "watchtower settings: validated, guarded, and an empty token keeps the saved one" do
      assert {403, _} = post("/api/config/watchtower", %{"url" => "http://w:8080"}, false)
      assert {400, %{"error" => "invalid_url"}} = post("/api/config/watchtower", %{"url" => "javascript:alert(1)"})

      assert {200, %{"has_token" => true}} = post("/api/config/watchtower", %{"url" => "http://w:8080", "token" => "t1"})
      assert {200, %{"has_token" => true}} = post("/api/config/watchtower", %{"url" => "http://w:8081", "token" => ""})
      assert AppConfig.get(:watchtower_token) == "t1"
      assert AppConfig.get(:watchtower_url) == "http://w:8081"
    end

    test "the daily check can be switched off and on, guarded and validated" do
      assert {403, _} = post("/api/update/settings", %{"check" => false}, false)
      assert {400, _} = post("/api/update/settings", %{"check" => "no"})
      assert {200, %{"check_enabled" => false}} = post("/api/update/settings", %{"check" => false})
      refute OpenPlaatoKeg.UpdateChecker.enabled?()
      assert {200, %{"check_enabled" => true}} = post("/api/update/settings", %{"check" => true})
    end

    test "status shows the versions, whether an updater is connected, and the notify flag" do
      conn = conn(:get, "/api/update/status") |> call()
      assert %{"current" => _, "available" => false, "can_update" => false, "notify" => true, "check_enabled" => true} = Poison.decode!(conn.resp_body)
    end

    test "'check now' is guarded" do
      assert {403, _} = post("/api/update/check", %{}, false)
    end
  end
end
