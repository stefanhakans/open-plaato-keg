defmodule OpenPlaatoKeg.BackupTest do
  # Uses the DETS tables, files and application env: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.AppConfig
  alias OpenPlaatoKeg.Backup
  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.{AirlockData, BeerDB, BeverageDB, KegData}

  @tables [:beer_db, :beverages, :keg_data, :airlock_data]
  @png Base.decode64!("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")
  @keg "e737614dcd1d1d596bd8669467ae869b"

  setup do
    previous_db = Application.get_env(:open_plaato_keg, :db)
    previous_config = Application.get_env(:open_plaato_keg, :app_config)
    on_exit(fn ->
      for t <- @tables, do: :dets.close(t)
      restore(:db, previous_db)
      restore(:app_config, previous_config)
    end)

    :ok
  end

  defp restore(key, nil), do: Application.delete_env(:open_plaato_keg, key)
  defp restore(key, value), do: Application.put_env(:open_plaato_keg, key, value)

  # A fresh, empty "server": its own database folder and tables.
  defp fresh_server do
    dir = Path.join(System.tmp_dir!(), "opk_backup_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "tap-handles"))
    Application.put_env(:open_plaato_keg, :db, file_path: Path.join(dir, "keg_data.bin"))
    Application.delete_env(:open_plaato_keg, :app_config)

    for t <- @tables do
      :dets.close(t)
      {:ok, _} = :dets.open_file(t, file: String.to_charlist(Path.join(dir, "#{t}.dets")))
    end

    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp populate(dir) do
    BeerDB.put_tap("tap1", %{tap_number: 1, tap_name: "Left", name: "Nessie", keg_id: @keg, handle_image: "nessie.png"})
    BeverageDB.put("b1", %{name: "Nessie", style: "American Pale Ale", og: "1.057", source: "beerxml"})
    KegData.publish(@keg, id: @keg, my_label: "Plaato New", desired_measure_unit: "2", amount_left: "2.28")
    AirlockData.publish("airlock-1", label: "Fermenter", brewfather_enabled: true, brewfather_url: "https://log.brewfather.net/stream?id=secret")
    BeerDB.put_handle("nessie.png", %{uploaded_at: "2026-12-15"})
    File.write!(Path.join([dir, "tap-handles", "nessie.png"]), @png)
    File.write!(Path.join([dir, "tap-handles", "logo"]), @png)
    AppConfig.put(:theme, %{"taplist_title" => "Stefans Bryggeri", "accent_color" => "#f59e0b"})
    AppConfig.put(:notifications, %{"last_pour" => true, "keg_offline" => false})
    AppConfig.put(:grainfather_api_token, "gf-secret-token")
  end

  defp export_json(opts \\ []), do: Poison.encode!(Backup.export(opts))

  test "export → import into an empty server restores the setup" do
    populate(fresh_server())
    json = export_json()

    dir = fresh_server()
    assert {:ok, %{taps: 1, beverages: 1, kegs: 1, airlocks: 1, tap_handles: 1, skipped: []}} = Backup.import(json, apply: true)

    assert %{tap_name: "Left", name: "Nessie", keg_id: @keg} = BeerDB.get_tap("tap1")
    assert %{name: "Nessie", og: "1.057"} = BeverageDB.get("b1")
    assert %{my_label: "Plaato New", desired_measure_unit: "2"} = KegData.get(@keg)
    assert KegData.get(@keg)[:amount_left] == nil, "measured values are not part of a backup"
    assert @keg in KegData.devices()
    assert %{label: "Fermenter", brewfather_enabled: true} = AirlockData.get("airlock-1")
    assert File.read!(Path.join([dir, "tap-handles", "nessie.png"])) == @png
    assert File.read!(Path.join([dir, "tap-handles", "logo"])) == @png
    assert AppConfig.get(:theme)["taplist_title"] == "Stefans Bryggeri"
    assert AppConfig.get(:notifications) == %{"last_pour" => true, "keg_offline" => false}
  end

  test "secrets are left out unless asked for" do
    populate(fresh_server())

    plain = export_json()
    refute plain =~ "gf-secret-token"
    refute plain =~ "stream?id=secret"

    with_secrets = export_json(include_secrets: true)
    assert with_secrets =~ "gf-secret-token"
    assert with_secrets =~ "stream?id=secret"
  end

  test "preview reports without writing anything" do
    populate(fresh_server())
    json = export_json()

    fresh_server()
    assert {:ok, %{taps: 1, beverages: 1}} = Backup.import(json)
    assert BeerDB.all_taps() == []
    assert BeverageDB.all() == []
  end

  test "invalid items and hostile files are skipped and reported" do
    dir = fresh_server()

    doc = %{
      "format" => "open-plaato-keg-backup",
      "version" => 1,
      "taps" => [%{"id" => "ok", "name" => "Fine"}, %{"id" => "../x", "name" => "bad id"}, %{"id" => "t2", "name" => %{"nested" => 1}}],
      "beverages" => "not a list",
      "kegs" => %{@keg => %{"my_label" => "L", "my_totally_new_field_xyz" => "x", "amount_left" => "99"}},
      "tap_handles" => [%{"filename" => "../../etc/passwd"}, %{"filename" => "ok.png"}],
      "files" => %{
        "tap-handles/../../evil.png" => Base.encode64(@png),
        "tap-handles/fake.png" => Base.encode64("<svg><script>alert(1)</script></svg>"),
        "somewhere/else.png" => Base.encode64(@png),
        "tap-handles/ok.png" => Base.encode64(@png)
      },
      "config" => %{"home_page" => "evil", "time_format" => "24h", "notifications" => %{"last_pour" => "yes", "keg_offline" => true}}
    }

    assert {:ok, summary} = Backup.import(Poison.encode!(doc), apply: true)
    assert summary.taps == 1
    assert summary.files == ["ok.png"]
    assert length(summary.skipped) == 7

    assert BeerDB.get_tap("ok")
    refute BeerDB.get_tap("../x")
    assert KegData.get(@keg) |> Map.take([:my_label, :amount_left]) == %{my_label: "L"}
    refute File.exists?(Path.join(dir, "evil.png"))
    refute File.exists?(Path.join([dir, "tap-handles", "fake.png"]))
    assert AppConfig.get(:time_format) == "24h"
    assert AppConfig.get(:home_page, "taplist") == "taplist"
    assert AppConfig.get(:notifications) == %{"keg_offline" => true}
  end

  test "documents that aren't backups are refused" do
    fresh_server()
    assert {:error, "not_json"} = Backup.import("nope")
    assert {:error, "not_a_backup"} = Backup.import(~s({"taps": []}))
    assert {:error, "unsupported_version"} = Backup.import(~s({"format": "open-plaato-keg-backup", "version": 99}))
  end

  describe "HTTP" do
    defp call(conn), do: HttpRouter.call(conn, HttpRouter.init([]))

    test "export downloads a file; both endpoints refuse cross-site requests" do
      populate(fresh_server())

      conn = conn(:post, "/api/backup/export", %{}) |> put_req_header("x-requested-with", "x") |> call()
      assert conn.status == 200
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~r/attachment; filename="open-plaato-keg-backup-\d{4}-\d{2}-\d{2}\.json"/
      assert %{"format" => "open-plaato-keg-backup"} = Poison.decode!(conn.resp_body)

      assert call(conn(:post, "/api/backup/export", %{})).status == 403
      assert call(conn(:post, "/api/backup/import", %{})).status == 403
    end

    test "import previews by default and applies with mode=apply" do
      populate(fresh_server())
      path = Path.join(System.tmp_dir!(), "opk_backup_upload_#{System.unique_integer([:positive])}.json")
      File.write!(path, export_json())
      on_exit(fn -> File.rm(path) end)
      upload = %Plug.Upload{path: path, filename: "backup.json", content_type: "application/json"}

      fresh_server()
      conn = conn(:post, "/api/backup/import", %{"file" => upload}) |> put_req_header("x-requested-with", "x") |> call()
      assert %{"applied" => false, "taps" => 1} = Poison.decode!(conn.resp_body)
      assert BeerDB.all_taps() == []

      conn =
        conn(:post, "/api/backup/import", %{"file" => upload, "mode" => "apply"})
        |> put_req_header("x-requested-with", "x")
        |> call()

      assert %{"applied" => true} = Poison.decode!(conn.resp_body)
      assert [%{name: "Nessie"}] = BeerDB.all_taps()
    end
  end
end
