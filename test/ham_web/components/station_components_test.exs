defmodule HamWeb.StationComponentsTest do
  use ExUnit.Case, async: true

  alias Ham.Radio.Broadcast
  alias HamWeb.StationComponents

  test "monogram/1 reads initials, ignoring bracketed asides" do
    assert StationComponents.monogram("Radio Paradise") == "RP"
    assert StationComponents.monogram("Universal Health Radio (粤語)") == "UH"
    assert StationComponents.monogram("上海戏剧曲艺广播（HLS）") == "上海"
    assert StationComponents.monogram("听·越剧") == "听越"
    assert StationComponents.monogram("(HLS)") == "FM"
  end

  test "dial_khz/1 lands on the AM band in 10 kHz steps" do
    broadcast = %Broadcast{name: "Somewhere", stream_url: "https://example.com/stream"}
    khz = StationComponents.dial_khz(broadcast)
    assert khz in 530..1700
    assert rem(khz, 10) == 0
    assert khz == StationComponents.dial_khz(%{broadcast | name: "Renamed"})
    assert StationComponents.dial_khz(nil) == nil
  end
end
