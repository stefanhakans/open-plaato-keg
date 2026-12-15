defmodule OpenPlaatoKeg.UpdateChecker do
  @moduledoc """
  Tells whether a newer release of this server exists.

  Once a day (and on request) it asks GitHub's public releases API for the
  latest release of the repository this build comes from (`Version.source_url/0`)
  and compares it with the running version. Releases are date-based tags
  (`v2026.12.3`); anything else is ignored. Nothing is sent to GitHub beyond
  an ordinary web request. Turn the daily check off with the `update_check`
  setting; "Check now" always works.

  Applying an update is `OpenPlaatoKeg.Updater`'s job.
  """
  use GenServer
  require Logger

  alias OpenPlaatoKeg.AppConfig
  alias OpenPlaatoKeg.Version

  @check_every_ms 24 * 60 * 60 * 1000
  @first_check_ms 10 * 1000
  @release_tag ~r/\Av(20\d\d)\.(\d+)\.(\d+)\z/

  # ── Pure helpers ───────────────────────────────────────────────────────

  @doc "`{2026, 12, 3}` for \"2026.12.3\", \"v2026.12.3\" or \"2026.12.3+abc1234\"; nil otherwise."
  def parse_version(version) when is_binary(version) do
    base = version |> String.trim() |> String.trim_leading("v") |> String.split("+") |> hd()

    case Regex.run(~r/\A(\d+)\.(\d+)\.(\d+)\z/, base) do
      [_, a, b, c] -> {String.to_integer(a), String.to_integer(b), String.to_integer(c)}
      _ -> nil
    end
  end

  def parse_version(_), do: nil

  @doc "Is `latest` a newer release than the running `current` version? A build after a release (`+sha`) counts as that release."
  def newer?(latest, current) do
    with l when not is_nil(l) <- parse_version(latest),
         c when not is_nil(c) <- parse_version(current) do
      l > c
    else
      _ -> false
    end
  end

  @doc "The release from GitHub's `releases/latest` JSON, or nil for drafts, pre-releases and tags that aren't date-based."
  def release_from_json(%{"tag_name" => tag} = json) when is_binary(tag) do
    if Regex.match?(@release_tag, tag) and json["draft"] != true and json["prerelease"] != true do
      %{
        version: String.trim_leading(tag, "v"),
        url: safe_url(json["html_url"]),
        published_at: json["published_at"]
      }
    end
  end

  def release_from_json(_), do: nil

  @doc "GitHub API address for the latest release of `https://github.com/owner/repo`."
  def api_url(source_url) do
    case Regex.run(~r{\Ahttps://github\.com/([\w.-]+)/([\w.-]+)\z}, source_url || "") do
      [_, owner, repo] -> {:ok, "https://api.github.com/repos/#{owner}/#{repo}/releases/latest"}
      _ -> :error
    end
  end

  defp safe_url("https://" <> _ = url), do: url
  defp safe_url(_), do: nil

  # ── Public API ─────────────────────────────────────────────────────────

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Current update status (see `build_status/2`)."
  def status do
    if GenServer.whereis(__MODULE__), do: GenServer.call(__MODULE__, :status), else: build_status(%{}, Version.current())
  end

  @doc "Asks GitHub now and returns the new status."
  def check_now do
    if GenServer.whereis(__MODULE__) do
      GenServer.call(__MODULE__, :check_now, 20_000)
    else
      build_status(check_state(%{}), Version.current())
    end
  end

  @doc "Is the daily check enabled? (on by default)"
  def enabled?, do: AppConfig.get(:update_check, true) != false

  @doc """
  The status shown in the UI. `state` holds the last result of a check
  (`:latest`, `:checked_at`, `:error`); `current` is the running version.
  """
  def build_status(state, current) do
    latest = state[:latest]

    %{
      current: current,
      latest: latest && latest.version,
      available: latest != nil and newer?(latest.version, current),
      release_url: latest && latest.url,
      published_at: latest && latest.published_at,
      checked_at: state[:checked_at],
      error: state[:error],
      check_enabled: enabled?(),
      can_update: OpenPlaatoKeg.Updater.configured?()
    }
  end

  # ── GenServer ──────────────────────────────────────────────────────────

  @impl true
  def init(:ok) do
    Process.send_after(self(), :check, @first_check_ms)
    {:ok, %{}}
  end

  @impl true
  def handle_call(:status, _from, state), do: {:reply, build_status(state, Version.current()), state}

  def handle_call(:check_now, _from, state) do
    state = check_state(state)
    {:reply, build_status(state, Version.current()), state}
  end

  @impl true
  def handle_info(:check, state) do
    Process.send_after(self(), :check, @check_every_ms)
    {:noreply, if(enabled?(), do: check_state(state), else: state)}
  end

  # Asks GitHub and returns the state with the result. A failed check keeps the
  # last known release and records the error.
  defp check_state(state) do
    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    case fetch() do
      {:ok, release} -> state |> Map.merge(%{latest: release, checked_at: now, error: nil})
      {:error, reason} -> state |> Map.merge(%{checked_at: now, error: reason})
    end
  end

  defp fetch do
    with {:ok, url} <- api_url(Version.source_url()),
         {:ok, %{status: 200, body: %{} = body}} <- request(url),
         %{} = release <- release_from_json(body) do
      {:ok, release}
    else
      :error -> {:error, "unknown_repository"}
      {:ok, %{status: 404}} -> {:error, "no_release_found"}
      {:ok, %{status: status}} -> {:error, "github_http_#{status}"}
      {:error, _} -> {:error, "github_unreachable"}
      nil -> {:error, "no_release_found"}
      _ -> {:error, "unexpected_response"}
    end
  end

  defp request(url) do
    options =
      [
        url: url,
        headers: [{"accept", "application/vnd.github+json"}, {"user-agent", "open-plaato-keg"}],
        receive_timeout: 10_000,
        retry: false
      ]
      |> Keyword.merge(Application.get_env(:open_plaato_keg, :update_req_options, []))

    Req.request(options)
  rescue
    error ->
      Logger.warning("Update check failed: #{Exception.message(error)}")
      {:error, error}
  end
end
