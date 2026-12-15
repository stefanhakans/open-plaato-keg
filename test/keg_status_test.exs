defmodule OpenPlaatoKeg.KegStatusTest do
  # Uses the keg_data table and the keg socket registry: not async.
  use ExUnit.Case
  use Plug.Test

  alias OpenPlaatoKeg.HttpRouter
  alias OpenPlaatoKeg.Models.KegData

  setup do
    dir = Path.join(System.tmp_dir!(), "open_plaato_keg_status_#{System.unique_integer([:positive])}")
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

  test "lists every keg with its connection and last_seen" do
    KegData.publish("online", id: "online", last_seen: "2026-12-15T20:00:00Z")
    KegData.publish("offline", id: "offline", last_seen: "2026-12-15T17:26:00Z")
    Registry.register(OpenPlaatoKeg.KegSocketRegistry, "online", :socket)

    conn = conn(:get, "/api/kegs/status") |> HttpRouter.call(HttpRouter.init([]))
    assert conn.status == 200

    assert [offline, online] = conn.resp_body |> Poison.decode!() |> Enum.sort_by(& &1["id"])
    assert %{"id" => "offline", "connected" => false, "last_seen" => "2026-12-15T17:26:00Z"} = offline
    assert %{"id" => "online", "connected" => true, "last_seen" => "2026-12-15T20:00:00Z"} = online
  end
end
