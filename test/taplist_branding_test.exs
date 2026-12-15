defmodule OpenPlaatoKeg.TaplistBrandingTest do
  # Mutates application env (database path, app config), so not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.AppConfig
  alias OpenPlaatoKeg.HttpRouter

  # Smallest valid PNG: 1x1 transparent pixel.
  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
       )

  setup do
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_branding_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    previous_db = Application.get_env(:open_plaato_keg, :db)
    previous_config = Application.get_env(:open_plaato_keg, :app_config)
    Application.put_env(:open_plaato_keg, :db, file_path: Path.join(dir, "keg_data.bin"))
    Application.delete_env(:open_plaato_keg, :app_config)

    on_exit(fn ->
      restore_env(:db, previous_db)
      restore_env(:app_config, previous_config)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  defp restore_env(key, nil), do: Application.delete_env(:open_plaato_keg, key)
  defp restore_env(key, value), do: Application.put_env(:open_plaato_keg, key, value)

  defp call(conn), do: HttpRouter.call(conn, HttpRouter.init([]))

  defp upload_logo(content, dir, same_origin \\ true) do
    path = Path.join(dir, "upload_#{System.unique_integer([:positive])}")
    File.write!(path, content)
    upload = %Plug.Upload{path: path, filename: "logo.png", content_type: "image/png"}
    conn = conn(:post, "/api/uploads/logo", %{"image" => upload})
    conn = if same_origin, do: put_req_header(conn, "x-requested-with", "open-plaato-keg"), else: conn
    call(conn)
  end

  describe "tap room name" do
    test "is saved with the theme, trimmed and capped at 40 characters" do
      conn = conn(:post, "/api/config/theme", %{"taplist_title" => "  Stefans Bryggeri  "}) |> call()
      assert conn.status == 200
      assert AppConfig.get(:theme)["taplist_title"] == "Stefans Bryggeri"

      conn(:post, "/api/config/theme", %{"taplist_title" => String.duplicate("Ö", 60)}) |> call()
      assert String.length(AppConfig.get(:theme)["taplist_title"]) == 40
    end

    test "non-text values are dropped" do
      conn(:post, "/api/config/theme", %{"taplist_title" => %{"a" => 1}}) |> call()
      refute Map.has_key?(AppConfig.get(:theme), "taplist_title")
    end
  end

  describe "logo" do
    test "a PNG is stored and served with its real type and nosniff", %{dir: dir} do
      assert call(conn(:get, "/uploads/logo")).status == 404

      assert upload_logo(@png, dir).status == 200

      conn = call(conn(:get, "/uploads/logo"))
      assert conn.status == 200
      assert conn.resp_body == @png
      assert get_resp_header(conn, "content-type") == ["image/png"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    test "SVG and other non-images are refused, whatever the browser claims", %{dir: dir} do
      svg = ~s{<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>}

      conn = upload_logo(svg, dir)
      assert conn.status == 400
      assert %{"error" => "unsupported_image"} = Poison.decode!(conn.resp_body)
      assert call(conn(:get, "/uploads/logo")).status == 404
    end

    test "files over 2 MB are refused", %{dir: dir} do
      conn = upload_logo(@png <> :binary.copy(<<0>>, 2_000_000), dir)
      assert conn.status == 400
      assert %{"error" => "file_too_large"} = Poison.decode!(conn.resp_body)
    end

    test "uploads and removals without the same-origin header are refused", %{dir: dir} do
      assert upload_logo(@png, dir, false).status == 403
      assert call(conn(:get, "/uploads/logo")).status == 404

      assert upload_logo(@png, dir).status == 200
      assert call(conn(:delete, "/api/uploads/logo")).status == 403
      assert call(conn(:get, "/uploads/logo")).status == 200

      conn = conn(:delete, "/api/uploads/logo") |> put_req_header("x-requested-with", "x") |> call()
      assert conn.status == 200
      assert call(conn(:get, "/uploads/logo")).status == 404
    end

    test "a request without a file is refused" do
      conn = conn(:post, "/api/uploads/logo", %{}) |> put_req_header("x-requested-with", "x") |> call()
      assert conn.status == 400
      assert %{"error" => "no_file"} = Poison.decode!(conn.resp_body)
    end
  end
end
