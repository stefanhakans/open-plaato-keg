defmodule OpenPlaatoKeg.BrewfatherApi do
  @moduledoc """
  Reads batch data from the Brewfather v2 REST API.
  Separate from the Brewfather module which *sends* airlock data to Brewfather.
  """
  require Logger

  @base_url "https://api.brewfather.app/v2"

  def fetch_batches(user_id, api_key) do
    auth = Base.encode64("#{user_id}:#{api_key}")
    url = "#{@base_url}/batches?include=measuredAbv,measuredOg,measuredFg,estimatedOg,estimatedFg,recipe.style.name,recipe.ibu,recipe.name,estimatedIbu,estimatedColor,batchNotes,tasteNotes&limit=50&order_by=batchNo&order_by_direction=desc"

    case Req.get(url, headers: [{"authorization", "Basic #{auth}"}]) do
      {:ok, %{status: 200, body: batches}} when is_list(batches) ->
        {:ok, batches}

      {:ok, %{status: 401}} ->
        {:error, "invalid_credentials"}

      {:ok, %{status: status, body: body}} ->
        Logger.warning("BrewfatherApi: unexpected response #{status} #{inspect(body)}")
        {:error, "HTTP #{status}"}

      {:error, reason} ->
        Logger.error("BrewfatherApi: request failed #{inspect(reason)}")
        {:error, inspect(reason)}
    end
  end

  def batch_to_beverage(batch) do
    srm = batch["estimatedColor"] || get_in(batch, ["recipe", "color"])

    %{
      name: "#{batch["name"]} #{batch["batchNo"]} - #{get_in(batch, ["recipe", "name"]) || ""}",
      brewery: batch["brewer"] || "",
      style: get_in(batch, ["recipe", "style", "name"]) || "",
      abv: to_string(batch["measuredAbv"] || batch["estimatedAbv"] || ""),
      ibu: to_string(get_in(batch, ["recipe", "ibu"]) || batch["estimatedIbu"] || ""),
      color: OpenPlaatoKeg.SrmColor.to_hex(srm),
      srm: if(srm, do: to_string(srm), else: ""),
      description: batch["batchNotes"] || "",
      tasting_notes: batch["tasteNotes"] || "",
      og: to_string(batch["measuredOg"] || batch["estimatedOg"] || ""),
      fg: to_string(batch["measuredFg"] || batch["estimatedFg"] || ""),
      source: "brewfather",
      brewfather_batch_id: batch["_id"] || ""
    }
  end
end
