defmodule OpenPlaatoKeg.GrainfatherImportTest do
  # Mutates application env and the beverages table, so not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.AppConfig
  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.BeverageDB

  @recipe %{"id" => 1001, "name" => "Fixture Pale Ale", "og" => 1.052, "fg" => 1.011, "abv" => 5.4}

  # Tests run with --no-start; Req.Test needs the :req application running.
  setup_all do
    {:ok, _} = Application.ensure_all_started(:req)
    :ok
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_gf_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    previous_db = Application.get_env(:open_plaato_keg, :db)
    previous_config = Application.get_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :db, file_path: Path.join(dir, "keg_data.bin"))
    Application.delete_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :grainfather_req_options, plug: {Req.Test, __MODULE__}, retry: false)

    :dets.close(:beverages)
    {:ok, _} = :dets.open_file(:beverages, file: String.to_charlist(Path.join(dir, "beverages.dets")))

    on_exit(fn ->
      :dets.close(:beverages)
      restore_env(:db, previous_db)
      restore_env(:app_config, previous_config)
      Application.delete_env(:open_plaato_keg, :grainfather_req_options)
      File.rm_rf!(dir)
    end)
  end

  defp restore_env(key, nil), do: Application.delete_env(:open_plaato_keg, key)
  defp restore_env(key, value), do: Application.put_env(:open_plaato_keg, key, value)

  # Same-origin requests from the beverages page carry X-Requested-With.
  defp call(method, path, params \\ %{}, same_origin \\ true) do
    conn = conn(method, path, params)
    conn = if same_origin, do: put_req_header(conn, "x-requested-with", "open-plaato-keg"), else: conn
    conn = HttpRouter.call(conn, HttpRouter.init([]))
    {conn.status, Poison.decode!(conn.resp_body)}
  end

  test "login stores only the token, which /api/config never returns" do
    Req.Test.stub(__MODULE__, fn conn -> Req.Test.json(conn, %{"api_token" => "tok123", "name" => "Test Brewer"}) end)

    assert {200, %{"connected" => true, "name" => "Test Brewer"}} =
             call(:post, "/api/config/grainfather", %{"email" => "brewer@example.com", "password" => "secret"})

    assert AppConfig.get(:grainfather_api_token) == "tok123"
    refute "secret" in Map.values(AppConfig.all())
    assert {200, %{"connected" => true}} = call(:get, "/api/config/grainfather")

    {200, config} = call(:get, "/api/config")
    refute Map.has_key?(config, "grainfather_api_token")

    config_file = Path.join(Path.dirname(Application.get_env(:open_plaato_keg, :db)[:file_path]), "app_config.json")
    assert %File.Stat{mode: mode} = File.stat!(config_file)
    assert Bitwise.band(mode, 0o077) == 0, "app_config.json must not be readable by other users"

    assert {200, %{"connected" => false}} = call(:post, "/api/config/grainfather/disconnect")
    assert AppConfig.get(:grainfather_api_token) == ""
  end

  test "state-changing calls without the same-origin header are refused" do
    AppConfig.put(:grainfather_api_token, "tok123")
    Req.Test.stub(__MODULE__, fn _conn -> flunk("Grainfather must not be called for a forged request") end)

    assert {403, %{"error" => "cross_site_request"}} =
             call(:post, "/api/config/grainfather", %{"email" => "a@b.c", "password" => "x"}, false)

    assert {403, _} = call(:post, "/api/config/grainfather/disconnect", %{}, false)
    assert {403, _} = call(:post, "/api/grainfather/import/recipe/1001", %{}, false)
    assert {403, _} = call(:post, "/api/grainfather/import/brew-session/1001/2002", %{}, false)
    assert AppConfig.get(:grainfather_api_token) == "tok123"
    assert BeverageDB.all() == []
  end

  test "importing a recipe stores it in the beverage library" do
    AppConfig.put(:grainfather_api_token, "tok123")

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/api/recipes/1001"
      Req.Test.json(conn, @recipe)
    end)

    assert {200, %{"status" => "ok", "id" => id, "name" => "Fixture Pale Ale"}} =
             call(:post, "/api/grainfather/import/recipe/1001")

    assert %{name: "Fixture Pale Ale", og: "1.052", source: "grainfather", created_at: _} = BeverageDB.get(id)
  end

  test "importing a brew session uses its measured gravities" do
    AppConfig.put(:grainfather_api_token, "tok123")

    Req.Test.stub(__MODULE__, fn conn ->
      case conn.request_path do
        "/api/recipes/1001/brew-sessions/2002" ->
          Req.Test.json(conn, %{"id" => 2002, "original_gravity" => 1.055, "final_gravity" => 1.009})

        "/api/recipes/1001" ->
          Req.Test.json(conn, @recipe)
      end
    end)

    assert {200, %{"id" => id}} = call(:post, "/api/grainfather/import/brew-session/1001/2002")
    assert %{og: "1.055", fg: "1.009", abv: "6.0"} = BeverageDB.get(id)
  end

  test "an expired token is cleared and the page is told to log in again" do
    AppConfig.put(:grainfather_api_token, "expired")
    Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{}) end)

    assert {401, %{"error" => "not_connected"}} = call(:get, "/api/grainfather/recipes")
    assert AppConfig.get(:grainfather_api_token) == ""
    assert {401, %{"error" => "not_connected"}} = call(:get, "/api/grainfather/brew-sessions")
  end
end
