defmodule OpenPlaatoKeg.Version do
  @moduledoc """
  The version shown in the web UI and returned by `GET /api/alive`.

  Releases of this fork are date based (CalVer) git tags: `v2026.12.0`,
  `v2026.12.1`, `v2027.1.0`, ... Only such `v20*` tags count, so tags
  inherited from the upstream project (`v0.1.97`) are ignored.

    * `APP_VERSION` (set in the Docker image at build time) wins.
    * Running from a git checkout: `2026.12.0` on a release tag,
      `2026.12.0+8920f7a` for later commits, and `0.1.97+8920f7a` (the
      upstream base version) before the first release.
    * Otherwise the base version from `.release/version`.
  """

  @base Mix.Project.config()[:version]

  @doc "The current version, worked out once and cached."
  def current do
    case :persistent_term.get({__MODULE__, :current}, nil) do
      nil ->
        version = compute()
        :persistent_term.put({__MODULE__, :current}, version)
        version

      version ->
        version
    end
  end

  defp compute do
    case System.get_env("APP_VERSION") do
      version when is_binary(version) and version != "" -> version
      _ -> from_git() || @base
    end
  end

  defp from_git do
    with {:ok, sha} <- git(["rev-parse", "--short=7", "HEAD"]) do
      tag = ok_or_nil(git(["describe", "--tags", "--match", "v20*", "--abbrev=0"]))
      exact? = match?({:ok, _}, git(["describe", "--tags", "--match", "v20*", "--exact-match"]))
      format(tag, exact?, sha, @base)
    else
      _ -> nil
    end
  end

  @doc """
  Builds the version from the latest release tag (or nil), whether HEAD is
  exactly that tag, the short commit id and the base version.
  """
  def format(tag, exact?, sha, base)
  def format("v" <> version, true, _sha, _base), do: version
  def format("v" <> version, false, sha, _base), do: "#{version}+#{sha}"
  def format(nil, _exact?, sha, base), do: "#{base}+#{sha}"

  @upstream_url "https://github.com/DarkJaeger/open-plaato-keg"

  @doc """
  The repository this build comes from, for the "Open Plaato" link:
  `APP_SOURCE_URL` (set in the Docker image), else the git remote `origin`,
  else the upstream project. Only https URLs are used.
  """
  def source_url do
    case :persistent_term.get({__MODULE__, :source_url}, nil) do
      nil ->
        url = compute_source_url()
        :persistent_term.put({__MODULE__, :source_url}, url)
        url

      url ->
        url
    end
  end

  defp compute_source_url do
    from_env = System.get_env("APP_SOURCE_URL")
    from_git = ok_or_nil(git(["remote", "get-url", "origin"]))

    Enum.find_value([from_env, from_git], @upstream_url, &normalize_url/1)
  end

  @doc """
  "git@github.com:owner/repo.git" or "https://github.com/owner/repo.git"
  → "https://github.com/owner/repo"; anything else that isn't https → nil.
  """
  def normalize_url(url) when is_binary(url) do
    url = url |> String.trim() |> String.replace_suffix(".git", "")

    url =
      case Regex.run(~r/\Agit@([\w.-]+):(.+)\z/, url) do
        [_, host, path] -> "https://#{host}/#{path}"
        nil -> url
      end

    if url =~ ~r{\Ahttps://[\w.-]+/[\w./-]+\z}, do: url
  end

  def normalize_url(_), do: nil

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> {:ok, String.trim(output)}
      _ -> :error
    end
  rescue
    # No git (e.g. inside the Docker image)
    _ -> :error
  end

  defp ok_or_nil({:ok, value}), do: value
  defp ok_or_nil(_), do: nil
end
