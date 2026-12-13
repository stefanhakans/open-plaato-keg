defmodule OpenPlaatoKeg.BeerXmlImportTest do
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.BeverageDB

  @fixture Path.expand("fixtures/beerxml/grainfather_export.xml", __DIR__)

  setup do
    :dets.close(:beverages)
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_beerxml_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    {:ok, _} = :dets.open_file(:beverages, file: String.to_charlist(Path.join(dir, "beverages.dets")))

    on_exit(fn ->
      :dets.close(:beverages)
      File.rm_rf!(dir)
    end)
  end

  defp upload(path, headers \\ [{"x-requested-with", "open-plaato-keg"}]) do
    upload = %Plug.Upload{path: path, filename: Path.basename(path), content_type: "text/xml"}

    headers
    |> Enum.reduce(conn(:post, "/api/beerxml/import", %{"file" => upload}), fn {k, v}, conn ->
      put_req_header(conn, k, v)
    end)
    |> HttpRouter.call(HttpRouter.init([]))
  end

  test "stores each recipe as a beverage and returns their ids" do
    conn = upload(@fixture)

    assert conn.status == 200
    assert %{"status" => "ok", "imported" => [%{"id" => id, "name" => "Fixture Pale Ale"}]} = Poison.decode!(conn.resp_body)

    assert %{name: "Fixture Pale Ale", style: "Blonde Ale", og: "1.052", source: "beerxml", created_at: _} =
             BeverageDB.get(id)
  end

  test "rejects a file that is not BeerXML" do
    path = Path.join(System.tmp_dir!(), "not_beerxml_#{System.unique_integer([:positive])}.xml")
    File.write!(path, "<HOPS/>")
    on_exit(fn -> File.rm(path) end)

    conn = upload(path)

    assert conn.status == 400
    assert %{"error" => "no_recipes"} = Poison.decode!(conn.resp_body)
    assert BeverageDB.all() == []
  end

  test "refuses requests without the same-origin header (cross-site forgery)" do
    conn = upload(@fixture, [])

    assert conn.status == 403
    assert %{"error" => "cross_site_request"} = Poison.decode!(conn.resp_body)
    assert BeverageDB.all() == []
  end

  test "requires a file" do
    conn =
      conn(:post, "/api/beerxml/import", %{})
      |> put_req_header("x-requested-with", "open-plaato-keg")
      |> HttpRouter.call(HttpRouter.init([]))

    assert conn.status == 400
    assert %{"error" => "no_file"} = Poison.decode!(conn.resp_body)
  end
end
