defmodule OpenPlaatoKeg.PourDetectorTest do
  use ExUnit.Case, async: true

  alias OpenPlaatoKeg.PourDetector

  # Feeds packets (keyword lists) through the detector, `ms_between` apart.
  defp run(packets, unit \\ "litre", ms_between \\ 500) do
    {_detector, pours} =
      packets
      |> Enum.with_index()
      |> Enum.reduce({PourDetector.new(), []}, fn {packet, i}, {d, acc} ->
        {d, pours} = PourDetector.update(d, packet, i * ms_between, unit)
        {d, acc ++ pours}
      end)

    pours
  end

  test "a real pour: amount drops, then the volume follows the pour end" do
    pours =
      run([
        [amount_left: "10.000"],
        [is_pouring: "255"],
        [amount_left: "9.850"],
        [amount_left: "9.670"],
        [is_pouring: "0"],
        [last_pour_string: "0.33L"]
      ])

    assert [%{volume: 0.33, volume_text: "0.33 L"}] = pours
  end

  test "a numeric last_pour gets the keg's unit" do
    pour = [[amount_left: "10.0"], [is_pouring: "255"], [amount_left: "9.6"], [is_pouring: "0"], [last_pour: "0.400"]]

    assert [%{volume_text: "0.40 L"}] = run(pour, "litre")
    assert [%{volume_text: "0.40 kg"}] = run(pour, "kg")
    assert [%{volume_text: "0.40 lbs"}] = run(pour, "lbs")
  end

  test "one notification per pour, even when both volume pins arrive" do
    pours =
      run([
        [amount_left: "10.0"],
        [is_pouring: "255"],
        [amount_left: "9.7"],
        [is_pouring: "0"],
        [last_pour_string: "0.30L", last_pour: "0.300"],
        [last_pour: "0.300"]
      ])

    assert length(pours) == 1
  end

  test "the last-pour value resent on (re)connect is not a pour" do
    assert run([[amount_left: "9.7", last_pour: "0.300", last_pour_string: "0.30L", is_pouring: "0"]]) == []
  end

  test "pressing on the scale: weight returns to where it started" do
    pours =
      run([
        [amount_left: "0.040"],
        [is_pouring: "255"],
        [amount_left: "2.000"],
        [amount_left: "6.730"],
        [amount_left: "0.040"],
        [is_pouring: "0"],
        [last_pour_string: "0.18L"]
      ])

    assert pours == []
  end

  test "a volume arriving long after the pour ended is ignored" do
    pours =
      run(
        [[amount_left: "10.0"], [is_pouring: "255"], [amount_left: "9.7"], [is_pouring: "0"], [], [last_pour_string: "0.30L"]],
        "litre",
        20_000
      )

    assert pours == []
  end

  test "a pour right after connecting, before any amount is known, still counts" do
    assert [%{volume_text: "0.25 L"}] = run([[is_pouring: "255"], [is_pouring: "0"], [last_pour_string: "0.25L"]])
  end

  test "a drop much smaller than the reported volume is scale noise, not a pour" do
    pours =
      run([[amount_left: "0.070"], [is_pouring: "255"], [amount_left: "3.0"], [amount_left: "0.040"], [is_pouring: "0"], [last_pour_string: "0.18L"]])

    assert pours == []
  end

  test "the amount drop may arrive shortly after the volume" do
    assert [%{volume_text: "0.30 L"}] =
             run([[amount_left: "10.0"], [is_pouring: "255"], [is_pouring: "0"], [last_pour_string: "0.30L"], [amount_left: "9.7"]])
  end

  test "a pouring flag that flickers without any weight change is not a pour" do
    assert run([[amount_left: "0.040"], [is_pouring: "255"], [is_pouring: "0"], [last_pour_string: "0.18L"], [amount_left: "0.040"]]) == []
  end

  test "a drop that arrives after the window has closed is ignored" do
    pours =
      run(
        [[amount_left: "10.0"], [is_pouring: "255"], [is_pouring: "0"], [last_pour_string: "0.30L"], [], [], [amount_left: "9.7"]],
        "litre",
        20_000
      )

    assert pours == []
  end

  test "consecutive pours each notify" do
    pour = fn before, after_pour, vol ->
      [[amount_left: before], [is_pouring: "255"], [amount_left: after_pour], [is_pouring: "0"], [last_pour_string: vol]]
    end

    pours = run(pour.("10.0", "9.7", "0.30L") ++ pour.("9.7", "9.4", "0.30L"))
    assert Enum.map(pours, & &1.volume_text) == ["0.30 L", "0.30 L"]
  end

  # Regression: the recorded keg session in local/bin (someone pressing on an
  # empty scale) must not produce a single notification.
  test "the recorded keg session produces no pours" do
    packets =
      Path.expand("../local/bin", __DIR__)
      |> File.ls!()
      |> Enum.sort_by(&(&1 |> String.replace(".bin", "") |> String.to_integer()))
      |> Enum.map(fn file ->
        Path.expand("../local/bin/#{file}", __DIR__)
        |> File.read!()
        |> OpenPlaatoKeg.BlynkProtocol.decode()
        |> OpenPlaatoKeg.PlaatoProtocol.decode()
        |> OpenPlaatoKeg.PlaatoData.decode()
      end)

    assert Enum.any?(packets, &Keyword.has_key?(&1, :last_pour_string)), "fixture should contain pour pins"
    assert run(packets) == []
  end
end
