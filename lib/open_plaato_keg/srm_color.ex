defmodule OpenPlaatoKeg.SrmColor do
  @moduledoc """
  Maps a beer color in SRM to a hex color for display.
  Shared by the Brewfather and BeerXML beverage imports.
  """

  @default "#c9a849"

  # SRM color lookup table (standard 40-entry scale)
  @srm_colors [
    {1,  "#FFE699"}, {2,  "#FFD878"}, {3,  "#FFCA5A"}, {4,  "#FFBF42"},
    {5,  "#FBB123"}, {6,  "#F8A600"}, {7,  "#F39C00"}, {8,  "#EA8F00"},
    {9,  "#E58500"}, {10, "#DE7C00"}, {11, "#D77200"}, {12, "#CF6900"},
    {13, "#CB6200"}, {14, "#C35900"}, {15, "#BB5100"}, {16, "#B54C00"},
    {17, "#B04500"}, {18, "#A63E00"}, {19, "#A13700"}, {20, "#9B3200"},
    {21, "#952D00"}, {22, "#8E2900"}, {23, "#882300"}, {24, "#821E00"},
    {25, "#7B1A00"}, {26, "#771900"}, {27, "#701400"}, {28, "#6A0F00"},
    {29, "#640B00"}, {30, "#5E0800"}, {31, "#590600"}, {32, "#560403"},
    {33, "#530403"}, {34, "#500403"}, {35, "#4D0403"}, {36, "#4A0403"},
    {37, "#470304"}, {38, "#440304"}, {39, "#410304"}, {40, "#3D0304"}
  ]

  @doc "Returns a hex color for an SRM value (number or numeric string); a neutral default otherwise."
  def to_hex(srm) when is_number(srm) do
    srm_int = srm |> round() |> max(1) |> min(40)

    case Enum.find(@srm_colors, fn {s, _} -> s == srm_int end) do
      {_, hex} -> hex
      nil -> @default
    end
  end

  def to_hex(srm) when is_binary(srm) do
    case Float.parse(srm) do
      {f, _} -> to_hex(f)
      :error -> @default
    end
  end

  def to_hex(_), do: @default
end
