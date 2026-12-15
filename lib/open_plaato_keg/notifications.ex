defmodule OpenPlaatoKeg.Notifications do
  @moduledoc """
  Notifications shown in the web UI (a pop-up on the Tap List and Kegs pages),
  each kind enabled separately in Dashboard Setup. All kinds are off by default.

  Kinds: "last_pour". Later kinds (low beer, temperature, leak) and delivery to
  phones can be added alongside.
  """

  require Logger

  alias OpenPlaatoKeg.AppConfig
  alias OpenPlaatoKeg.Models.BeerDB
  alias OpenPlaatoKeg.Models.KegData
  alias OpenPlaatoKeg.WebSocketHandler

  @kinds ["last_pour"]

  def kinds, do: @kinds

  @doc "Current settings: every kind with its on/off state."
  def settings do
    saved = AppConfig.get(:notifications, %{}) || %{}
    Map.new(@kinds, fn kind -> {kind, Map.get(saved, kind) == true} end)
  end

  @doc "Turns known kinds on or off; unknown keys and non-boolean values are ignored."
  def update_settings(params) when is_map(params) do
    updated =
      Enum.reduce(@kinds, settings(), fn kind, acc ->
        case Map.get(params, kind) do
          value when is_boolean(value) -> Map.put(acc, kind, value)
          _ -> acc
        end
      end)

    AppConfig.put(:notifications, updated)
    updated
  end

  def enabled?(kind), do: Map.get(settings(), kind, false)

  @doc "A finished pour on a keg (from PourDetector). Sent only when enabled."
  def last_pour(keg_id, %{volume: volume, volume_text: volume_text}) do
    keg = KegData.get(keg_id)

    # A CO2 bottle on the scale has no pours to celebrate.
    if not enabled?("last_pour"),
      do: Logger.info("Pour on keg #{keg_id}: no notification, Last pour notifications are off")

    if enabled?("last_pour") and keg[:keg_mode_c02_beer] != "2" do
      {beer, place} = names(keg_id, keg)
      of_beer = if beer, do: " of #{beer}", else: ""

      broadcast(%{
        kind: "last_pour",
        keg_id: keg_id,
        title: "Cheers! 🍺",
        text: "#{volume_text}#{of_beer} poured from #{place}.",
        volume: volume
      })
    end

    :ok
  end

  @doc "Sends a sample notification so the user can see how it looks."
  def send_test do
    broadcast(%{
      kind: "test",
      title: "Cheers! 🍺",
      text: "0.33 L of Test Ale poured from Tap 1. (This is a test notification.)"
    })
  end

  defp broadcast(notification) do
    notification
    |> Map.put(:at, DateTime.utc_now() |> DateTime.to_iso8601())
    |> WebSocketHandler.broadcast_notification()
  end

  # The beer and the tap's name from the tap linked to this keg, falling back to
  # the keg's own label.
  defp names(keg_id, keg) do
    tap = Enum.find(all_taps(), fn tap -> tap[:keg_id] == keg_id end)

    beer = present(tap && tap[:name])

    place =
      present(tap && tap[:tap_name]) ||
        (tap && tap[:tap_number] && "Tap #{tap[:tap_number]}") ||
        present(keg[:my_label]) ||
        "your keg"

    {beer, place}
  end

  defp all_taps do
    BeerDB.all_taps()
  rescue
    _ -> []
  end

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_), do: nil
end
