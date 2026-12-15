defmodule OpenPlaatoKeg.BlynkProtocolTest do
  use ExUnit.Case, async: true

  alias OpenPlaatoKeg.BlynkProtocol

  @frame <<20, 0, 193, 0, 11, "vw", 0, "47", 0, "0.18L">>
  @decoded {:hardware, 193, 11, <<"vw", 0, "47", 0, "0.18L">>}

  test "decodes complete frames, also several in one read" do
    assert BlynkProtocol.decode(@frame) == [@decoded]
    assert BlynkProtocol.decode(@frame <> @frame) == [@decoded, @decoded]
  end

  # Weak Wi-Fi can split a frame across TCP reads; that must not crash the
  # connection's processor.
  test "a frame cut short keeps what was complete instead of raising" do
    assert BlynkProtocol.decode(binary_part(@frame, 0, 9)) == []
    assert BlynkProtocol.decode(@frame <> binary_part(@frame, 0, 9)) == [@decoded]
  end

  test "less than a frame header decodes to nothing" do
    assert BlynkProtocol.decode(<<20, 0>>) == []
    assert BlynkProtocol.decode(<<>>) == []
  end
end
