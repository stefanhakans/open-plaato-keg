defmodule OpenPlaatoKeg.UpdateCheckerTest do
  # Mutates application env (HTTP stubs, app config): not async.
  use ExUnit.Case

  alias OpenPlaatoKeg.UpdateChecker

  describe "versions" do
    test "parse date-based versions, with or without v and commit suffix" do
      assert UpdateChecker.parse_version("2026.12.3") == {2026, 12, 3}
      assert UpdateChecker.parse_version("v2026.12.3") == {2026, 12, 3}
      assert UpdateChecker.parse_version("2026.12.3+abc1234") == {2026, 12, 3}
      assert UpdateChecker.parse_version("0.1.97+abc1234") == {0, 1, 97}
      for bad <- ["", "latest", "2026.12", "v2026.12.3-rc1", nil], do: assert(UpdateChecker.parse_version(bad) == nil, inspect(bad))
    end

    test "a release is newer only when its numbers are higher" do
      assert UpdateChecker.newer?("2026.12.4", "2026.12.3")
      assert UpdateChecker.newer?("2027.1.0", "2026.12.9")
      assert UpdateChecker.newer?("2026.12.10", "2026.12.9"), "numbers, not text"
      refute UpdateChecker.newer?("2026.12.3", "2026.12.3")
      refute UpdateChecker.newer?("2026.12.2", "2026.12.3")
    end

    test "a build after a release counts as that release; before any release everything is newer" do
      refute UpdateChecker.newer?("2026.12.3", "2026.12.3+abc1234")
      assert UpdateChecker.newer?("2026.12.4", "2026.12.3+abc1234")
      assert UpdateChecker.newer?("2026.12.0", "0.1.97+abc1234")
    end

    test "unparsable versions are never reported as newer" do
      refute UpdateChecker.newer?("nonsense", "2026.12.3")
      refute UpdateChecker.newer?("2026.12.4", "dev")
    end
  end

  describe "GitHub release JSON" do
    @json %{"tag_name" => "v2026.12.4", "html_url" => "https://github.com/o/r/releases/tag/v2026.12.4", "published_at" => "2026-12-20T10:00:00Z"}

    test "a normal release" do
      assert %{version: "2026.12.4", url: "https://github.com/o/r/releases/tag/v2026.12.4", published_at: "2026-12-20T10:00:00Z"} =
               UpdateChecker.release_from_json(@json)
    end

    test "drafts, pre-releases and other tags are ignored" do
      assert UpdateChecker.release_from_json(Map.put(@json, "draft", true)) == nil
      assert UpdateChecker.release_from_json(Map.put(@json, "prerelease", true)) == nil
      assert UpdateChecker.release_from_json(%{@json | "tag_name" => "v0.1.97"}) == nil
      assert UpdateChecker.release_from_json(%{@json | "tag_name" => "latest"}) == nil
      assert UpdateChecker.release_from_json(%{"nothing" => 1}) == nil
    end

    test "a link that isn't https is dropped" do
      assert %{url: nil} = UpdateChecker.release_from_json(%{@json | "html_url" => "javascript:alert(1)"})
    end

    test "the API address comes from the repository address, and only from a GitHub one" do
      assert UpdateChecker.api_url("https://github.com/tinkernord/open-plaato-keg") ==
               {:ok, "https://api.github.com/repos/tinkernord/open-plaato-keg/releases/latest"}

      assert UpdateChecker.api_url("https://example.com/a/b") == :error
      assert UpdateChecker.api_url(nil) == :error
    end
  end

  describe "checking" do
    setup do
      {:ok, _} = Application.ensure_all_started(:req)
      Application.put_env(:open_plaato_keg, :update_req_options, plug: {Req.Test, __MODULE__})
      System.put_env("APP_VERSION", "2026.12.3")
      :persistent_term.erase({OpenPlaatoKeg.Version, :current})

      on_exit(fn ->
        Application.delete_env(:open_plaato_keg, :update_req_options)
        System.delete_env("APP_VERSION")
        :persistent_term.erase({OpenPlaatoKeg.Version, :current})
      end)
    end

    test "reports a newer release" do
      Req.Test.stub(__MODULE__, fn conn ->
        assert conn.request_path =~ ~r{^/repos/.+/.+/releases/latest$}
        Req.Test.json(conn, @json)
      end)

      assert %{current: "2026.12.3", latest: "2026.12.4", available: true, error: nil, checked_at: checked} = UpdateChecker.check_now()
      assert is_binary(checked)
    end

    test "no update when already on the latest release" do
      Req.Test.stub(__MODULE__, fn conn -> Req.Test.json(conn, %{@json | "tag_name" => "v2026.12.3"}) end)
      assert %{available: false, latest: "2026.12.3"} = UpdateChecker.check_now()
    end

    test "failures are reported, not raised" do
      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(403) |> Req.Test.json(%{"message" => "rate limited"}) end)
      assert %{available: false, latest: nil, error: "github_http_403"} = UpdateChecker.check_now()

      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{}) end)
      assert %{error: "no_release_found"} = UpdateChecker.check_now()

      Req.Test.stub(__MODULE__, fn conn -> Req.Test.transport_error(conn, :econnrefused) end)
      assert %{error: "github_unreachable"} = UpdateChecker.check_now()
    end
  end
end
