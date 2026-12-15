defmodule OpenPlaatoKeg.VersionTest do
  use ExUnit.Case, async: true

  alias OpenPlaatoKeg.Version

  describe "format/4 (date-based release tags)" do
    test "on a release tag: the date version" do
      assert Version.format("v2026.12.0", true, "8920f7a", "0.1.97") == "2026.12.0"
    end

    test "after a release: the release plus the commit" do
      assert Version.format("v2026.12.0", false, "8920f7a", "0.1.97") == "2026.12.0+8920f7a"
    end

    test "before the first release: the upstream base plus the commit" do
      assert Version.format(nil, false, "8920f7a", "0.1.97") == "0.1.97+8920f7a"
    end
  end

  describe "normalize_url/1" do
    test "turns git remotes into https repository links" do
      assert Version.normalize_url("git@github.com:stefanhakans/open-plaato-keg.git") ==
               "https://github.com/stefanhakans/open-plaato-keg"

      assert Version.normalize_url("https://github.com/stefanhakans/open-plaato-keg.git\n") ==
               "https://github.com/stefanhakans/open-plaato-keg"
    end

    test "rejects anything that isn't a plain https link" do
      for url <- ["javascript:alert(1)", "http://github.com/a/b", ~s(https://x/"><script>), "", nil] do
        assert Version.normalize_url(url) == nil, inspect(url)
      end
    end
  end
end
