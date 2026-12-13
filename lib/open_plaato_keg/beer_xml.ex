defmodule OpenPlaatoKeg.BeerXml do
  @moduledoc """
  Imports recipes from BeerXML 1.0 files (as exported by Grainfather, Brewfather,
  BeerSmith and others) and maps each recipe to a beverage-library entry.

  Uses OTP's SAX parser, which does not create atoms from element names, so
  untrusted files cannot exhaust the atom table. Documents with a DOCTYPE or
  ENTITY declaration are rejected: BeerXML never needs them, and they enable
  entity-expansion attacks. Only byte-oriented encodings (UTF-8, ISO-8859-1)
  are accepted — in UTF-16/32 the DOCTYPE check could not see the markup.
  """

  alias OpenPlaatoKeg.BeverageFields

  @max_size 5_000_000

  @doc """
  Parses a BeerXML document and returns one beverage map per `<RECIPE>`.

  Returns `{:ok, beverages}` or `{:error, reason}`, where reason is one of
  `"file_too_large"`, `"unsupported_encoding"`, `"doctype_not_allowed"`,
  `"invalid_xml"` or `"no_recipes"`.
  """
  @spec parse(binary()) :: {:ok, [map()]} | {:error, String.t()}
  def parse(xml) when is_binary(xml) do
    cond do
      byte_size(xml) > @max_size -> {:error, "file_too_large"}
      String.contains?(xml, <<0>>) -> {:error, "unsupported_encoding"}
      Regex.match?(~r/<!(DOCTYPE|ENTITY)/i, xml) -> {:error, "doctype_not_allowed"}
      true -> parse_document(xml)
    end
  end

  defp parse_document(xml) do
    case :xmerl_sax_parser.stream(xml, event_fun: &handle_event/3, event_state: [root()]) do
      {:ok, [{"#root", children, _text}], _rest} ->
        case find_all(children, "RECIPE") do
          [] -> {:error, "no_recipes"}
          recipes -> {:ok, Enum.map(recipes, &recipe_to_beverage/1)}
        end

      _ ->
        {:error, "invalid_xml"}
    end
  rescue
    _ -> {:error, "invalid_xml"}
  end

  # ── SAX → small element tree ──────────────────────────────────────────
  # Each element is {name, children, text}. While parsing, children and text
  # are accumulated in reverse on a stack whose bottom is a synthetic root.

  defp root, do: {"#root", [], []}

  defp handle_event({:startElement, _uri, local_name, _qname, _attrs}, _loc, stack) do
    name = local_name |> List.to_string() |> String.upcase()
    [{name, [], []} | stack]
  end

  defp handle_event({:characters, chars}, _loc, [{name, children, text} | rest]) do
    [{name, children, [List.to_string(chars) | text]} | rest]
  end

  defp handle_event({:endElement, _uri, _local_name, _qname}, _loc, [current | [parent | rest]]) do
    {name, children, text} = current
    element = {name, Enum.reverse(children), text |> Enum.reverse() |> IO.iodata_to_binary() |> String.trim()}
    {pname, pchildren, ptext} = parent
    [{pname, [element | pchildren], ptext} | rest]
  end

  defp handle_event(_event, _loc, stack), do: stack

  defp find_all(elements, wanted) do
    Enum.flat_map(elements, fn
      {^wanted, _, _} = el -> [el]
      {_, children, _} -> find_all(children, wanted)
    end)
  end

  defp child({_, children, _}, wanted) do
    Enum.find(children, fn {name, _, _} -> name == wanted end)
  end

  defp child(nil, _), do: nil

  defp text(element, wanted) do
    case child(element, wanted) do
      {_, _, text} -> text
      nil -> ""
    end
  end

  # ── Recipe → beverage ─────────────────────────────────────────────────

  @doc false
  def recipe_to_beverage(recipe) do
    og = gravity(recipe, ["OG", "EST_OG"])
    fg = gravity(recipe, ["FG", "EST_FG"])
    abv = number(recipe, ["ABV", "EST_ABV"]) || BeverageFields.abv(og, fg)
    srm = color_srm(text(recipe, "EST_COLOR"))

    %{
      name: text(recipe, "NAME"),
      brewery: text(recipe, "BREWER"),
      style: recipe |> child("STYLE") |> text("NAME"),
      abv: BeverageFields.format(abv, 1),
      ibu: BeverageFields.format(number(recipe, ["IBU", "EST_IBU"]), 0),
      color: OpenPlaatoKeg.SrmColor.to_hex(srm),
      srm: BeverageFields.format(srm, 1),
      description: text(recipe, "NOTES"),
      tasting_notes: text(recipe, "TASTE_NOTES"),
      og: BeverageFields.format(og, 3),
      fg: BeverageFields.format(fg, 3),
      source: "beerxml",
      brewfather_batch_id: ""
    }
  end

  # First field (in priority order) holding a plausible specific gravity.
  # Measured OG/FG win over the EST_ display fields; unmeasured values
  # (0, 1.000) are skipped.
  defp gravity(recipe, fields) do
    Enum.find_value(fields, fn field -> BeverageFields.gravity(text(recipe, field)) end)
  end

  defp number(recipe, fields) do
    Enum.find_value(fields, fn field -> BeverageFields.parse_number(text(recipe, field)) end)
  end

  # BeerXML color is SRM; display fields may carry a unit ("12 EBC").
  defp color_srm(raw) do
    case BeverageFields.parse_number(raw) do
      nil -> nil
      value -> if raw =~ ~r/EBC/i, do: value / 1.97, else: value
    end
  end
end
