defmodule OpenPlaatoKeg.BeverageFields do
  @moduledoc """
  Value parsing and formatting shared by the beverage importers
  (BeerXML, Grainfather), so every import fills the library the same way:
  gravities as "1.057", ABV and SRM with one decimal, IBU as an integer.
  """

  @doc """
  Parses a number from a number or a string. Strings may carry units
  ("6.2 %", "37 IBUs") or a decimal comma ("1,010"). Returns a float or nil.
  """
  def parse_number(value) when is_integer(value), do: value / 1
  def parse_number(value) when is_float(value), do: value

  def parse_number(value) when is_binary(value) do
    case Regex.run(~r/-?\d+(?:[.,]\d+)?/, value) do
      [match] ->
        {number, ""} = match |> String.replace(",", ".") |> Float.parse()
        number

      nil ->
        nil
    end
  end

  def parse_number(_), do: nil

  @doc """
  Parses a plausible specific gravity (1.000 < SG < 1.200). Gravity points
  ("1057") are converted to SG. Zero, 1.000 and anything else — which in
  exports usually means "not measured" — give nil.
  """
  def gravity(value) do
    case parse_number(value) do
      sg when is_float(sg) and sg > 1.0 and sg < 1.2 -> sg
      points when is_float(points) and points > 1000 and points < 1200 -> points / 1000
      _ -> nil
    end
  end

  @doc "ABV from OG and FG, with the same formula as manual beverage entry."
  def abv(og, fg) when is_float(og) and is_float(fg), do: (og - fg) * 131.25
  def abv(_, _), do: nil

  @doc "Formats a float with the given number of decimals (0 → integer); nil → \"\"."
  def format(nil, _decimals), do: ""
  def format(value, 0), do: value |> round() |> Integer.to_string()
  def format(value, decimals), do: :erlang.float_to_binary(value / 1, decimals: decimals)
end
