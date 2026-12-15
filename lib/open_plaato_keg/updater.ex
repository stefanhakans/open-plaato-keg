defmodule OpenPlaatoKeg.Updater do
  @moduledoc """
  Applies an update by asking Watchtower (the maintained fork,
  nicholas-fedor/watchtower; the archived original speaks the same API) to
  pull the newest image and restart this container.

  Watchtower's address and token come from the System page (stored in the app
  config) or, when those are empty, from the `WATCHTOWER_URL` and
  `WATCHTOWER_TOKEN` environment variables, which the Raspberry Pi
  docker-compose file sets so nothing needs typing in.

  Before asking, a backup of the setup (no secrets) is saved in the database
  folder (`OpenPlaatoKeg.Backup.save_to_disk/0`), so a bad update can be undone.
  """
  require Logger

  alias OpenPlaatoKeg.AppConfig

  @doc "`{url, token}`: the page's settings, else the environment's, else empty strings."
  def settings do
    {pick(AppConfig.get(:watchtower_url, ""), System.get_env("WATCHTOWER_URL")),
     pick(AppConfig.get(:watchtower_token, ""), System.get_env("WATCHTOWER_TOKEN"))}
  end

  def configured?, do: elem(settings(), 0) != ""

  @doc """
  Saves a backup, then triggers the update without waiting for it to finish
  (the update restarts this very server). Returns `{:ok, backup_file_name}` or
  `{:error, reason}` — `"not_configured"`, `"watchtower_unreachable"`,
  `"watchtower_rejected"` (with the HTTP status in the log) or `"backup_failed"`.
  """
  def trigger do
    {url, token} = settings()

    cond do
      url == "" -> {:error, "not_configured"}
      not String.starts_with?(url, ["http://", "https://"]) -> {:error, "not_configured"}
      true -> backup_then_update(String.trim_trailing(url, "/"), token)
    end
  end

  defp backup_then_update(url, token) do
    with {:ok, backup} <- save_backup(),
         :ok <- request_update(url, token) do
      Logger.info("Update requested from Watchtower (backup #{backup})")
      {:ok, backup}
    end
  end

  defp save_backup do
    case OpenPlaatoKeg.Backup.save_to_disk() do
      {:ok, name} ->
        {:ok, name}

      {:error, reason} ->
        Logger.error("Pre-update backup failed: #{inspect(reason)}")
        {:error, "backup_failed"}
    end
  end

  defp request_update(url, token) do
    headers = if token != "", do: [{"authorization", "Bearer #{token}"}], else: []

    options =
      [method: :post, url: "#{url}/v1/update?async=true", headers: headers, receive_timeout: 15_000, retry: false]
      |> Keyword.merge(Application.get_env(:open_plaato_keg, :watchtower_req_options, []))

    case Req.request(options) do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      {:ok, %{status: status, body: body}} ->
        Logger.warning("Watchtower returned #{status}: #{inspect(body)}")
        {:error, "watchtower_rejected"}

      {:error, reason} ->
        Logger.warning("Watchtower unreachable: #{inspect(reason)}")
        {:error, "watchtower_unreachable"}
    end
  end

  defp pick(stored, fallback) do
    case {stored, fallback} do
      {s, _} when is_binary(s) and s != "" -> s
      {_, f} when is_binary(f) -> String.trim(f)
      _ -> ""
    end
  end
end
