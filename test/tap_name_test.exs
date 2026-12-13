defmodule OpenPlaatoKeg.TapNameTest do
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.BeerDB

  setup do
    :dets.close(:beer_db)
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_taps_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    {:ok, _} = :dets.open_file(:beer_db, file: String.to_charlist(Path.join(dir, "beer_db.dets")))

    on_exit(fn ->
      :dets.close(:beer_db)
      File.rm_rf!(dir)
    end)
  end

  defp save_tap(params) do
    conn(:post, "/api/taps/tap1", params) |> HttpRouter.call(HttpRouter.init([]))
  end

  test "a tap keeps its optional name, trimmed and capped at 60 characters" do
    assert save_tap(%{"tap_number" => "2", "tap_name" => "  Keezer left  ", "name" => "Pale Ale"}).status == 200
    assert %{tap_number: 2, tap_name: "Keezer left", name: "Pale Ale"} = BeerDB.get_tap("tap1")

    save_tap(%{"tap_number" => "2", "tap_name" => String.duplicate("x", 80), "name" => "Pale Ale"})
    assert String.length(BeerDB.get_tap("tap1").tap_name) == 60
  end

  test "taps without a name still work" do
    save_tap(%{"tap_number" => "1", "name" => "Stout"})
    assert %{tap_name: "", tap_number: 1} = BeerDB.get_tap("tap1")
  end
end
