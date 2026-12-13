defmodule OpenPlaatoKeg.BeerXmlTest do
  use ExUnit.Case, async: true

  alias OpenPlaatoKeg.BeerXml

  @fixtures Path.expand("fixtures/beerxml", __DIR__)

  defp recipe_xml(fields, encoding \\ "UTF-8") do
    ~s(<?xml version="1.0" encoding="#{encoding}"?><RECIPES><RECIPE>#{fields}</RECIPE></RECIPES>)
  end

  describe "Grainfather export" do
    test "maps recipe fields to a beverage" do
      xml = File.read!(Path.join(@fixtures, "grainfather_export.xml"))

      assert {:ok, [beverage]} = BeerXml.parse(xml)

      assert beverage == %{
               name: "Fixture Pale Ale",
               brewery: "Test Brewer",
               style: "Blonde Ale",
               abv: "5.4",
               ibu: "32",
               og: "1.052",
               fg: "1.011",
               srm: "6.3",
               color: "#F8A600",
               description: "",
               tasting_notes: "",
               source: "beerxml",
               brewfather_batch_id: ""
             }
    end

    test "takes the recipe NAME, not the NAME of nested hops or fermentables" do
      xml =
        recipe_xml(
          "<HOPS><HOP><NAME>Cascade</NAME></HOP></HOPS><NAME>Fixture Pale Ale</NAME>" <>
            "<STYLE><NAME>Blonde Ale</NAME></STYLE>"
        )

      assert {:ok, [%{name: "Fixture Pale Ale", style: "Blonde Ale"}]} = BeerXml.parse(xml)
    end
  end

  describe "field handling" do
    test "decodes ISO-8859-1 documents" do
      xml = recipe_xml("<NAME>Br" <> <<0xE4>> <> "u</NAME><BREWER>M" <> <<0xFC>> <> "ller</BREWER>", "ISO-8859-1")

      assert {:ok, [%{name: "Bräu", brewery: "Müller"}]} = BeerXml.parse(xml)
    end

    test "prefers measured OG/FG over estimates, skipping unmeasured zeros" do
      xml =
        recipe_xml(
          "<NAME>B</NAME><OG>1.062</OG><EST_OG>1.057</EST_OG><FG>0</FG><EST_FG>1.012</EST_FG>"
        )

      assert {:ok, [%{og: "1.062", fg: "1.012"}]} = BeerXml.parse(xml)
    end

    test "parses display values with units, decimal commas and gravity points" do
      xml =
        recipe_xml(
          "<NAME>B</NAME><EST_OG>1057 SG</EST_OG><EST_FG>1,010 SG</EST_FG>" <>
            "<EST_ABV>6,2 %</EST_ABV><IBU>36.6 IBUs</IBU><EST_COLOR>4.1 SRM</EST_COLOR>"
        )

      assert {:ok, [bev]} = BeerXml.parse(xml)
      assert %{og: "1.057", fg: "1.010", abv: "6.2", ibu: "37", srm: "4.1"} = bev
    end

    test "converts EBC colour to SRM" do
      xml = recipe_xml("<NAME>B</NAME><EST_COLOR>19.7 EBC</EST_COLOR>")

      assert {:ok, [%{srm: "10.0", color: "#DE7C00"}]} = BeerXml.parse(xml)
    end

    test "calculates ABV from OG and FG when the file has none" do
      xml = recipe_xml("<NAME>B</NAME><EST_OG>1.050</EST_OG><EST_FG>1.010</EST_FG>")

      assert {:ok, [%{abv: "5.3"}]} = BeerXml.parse(xml)
    end

    test "leaves missing values empty" do
      assert {:ok, [bev]} = BeerXml.parse(recipe_xml("<NAME>Plain</NAME>"))
      assert %{abv: "", ibu: "", og: "", fg: "", srm: "", style: "", color: "#c9a849"} = bev
    end

    test "imports every recipe in the file" do
      xml = ~s(<RECIPES><RECIPE><NAME>One</NAME></RECIPE><RECIPE><NAME>Two</NAME></RECIPE></RECIPES>)

      assert {:ok, [%{name: "One"}, %{name: "Two"}]} = BeerXml.parse(xml)
    end
  end

  describe "rejected input" do
    test "invalid XML" do
      assert {:error, "invalid_xml"} = BeerXml.parse("<RECIPES><RECIPE>")
      assert {:error, "invalid_xml"} = BeerXml.parse("not xml at all")
    end

    test "well-formed XML without recipes" do
      assert {:error, "no_recipes"} = BeerXml.parse("<HOPS><HOP><NAME>Citra</NAME></HOP></HOPS>")
    end

    test "DOCTYPE and ENTITY declarations" do
      xml = ~s(<?xml version="1.0"?><!DOCTYPE r [<!ENTITY a "x">]><RECIPES><RECIPE><NAME>&a;</NAME></RECIPE></RECIPES>)

      assert {:error, "doctype_not_allowed"} = BeerXml.parse(xml)
    end

    test "UTF-16 documents, which could hide a DOCTYPE from the check" do
      doc = ~s(<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE r [<!ENTITY a "x">]><RECIPES><RECIPE><NAME>&a;</NAME></RECIPE></RECIPES>)
      utf16 = <<0xFF, 0xFE>> <> :unicode.characters_to_binary(doc, :utf8, {:utf16, :little})

      assert {:error, "unsupported_encoding"} = BeerXml.parse(utf16)
    end

    test "oversized files" do
      assert {:error, "file_too_large"} = BeerXml.parse(String.duplicate(" ", 5_000_001))
    end
  end
end
