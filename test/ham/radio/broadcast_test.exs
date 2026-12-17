defmodule Ham.Radio.BroadcastTest do
  use ExUnit.Case, async: true

  import Ham.RadioFixtures, only: [directory_entry: 1]

  alias Ham.Radio.Broadcast
  alias Ham.Radio.Sanitize

  describe "from_directory/1" do
    test "prefers the resolved URL and cleans every field" do
      b =
        Broadcast.from_directory(
          directory_entry(%{
            "name" => "  Jade Flute  ",
            "countrycode" => "cn",
            "codec" => "aac+",
            "homepage" => "javascript:alert(1)",
            "tags" => "Chinese, , traditional,chinese,guqin,folk,extra"
          })
        )

      assert b.name == "Jade Flute"
      assert b.stream_url =~ ~r{^https://radio.example/\d+\.mp3$}
      assert b.country_code == "CN"
      assert b.codec == "AAC+"
      assert b.homepage == nil
      assert b.tags == ~w(chinese traditional guqin folk extra)
    end

    test "rejects entries without a playable URL or name" do
      assert Broadcast.from_directory(directory_entry(%{"url_resolved" => "", "url" => "nope"})) ==
               nil

      assert Broadcast.from_directory(directory_entry(%{"name" => " "})) == nil
    end

    test "tidies language lists and forgets unknown codecs" do
      b =
        Broadcast.from_directory(
          directory_entry(%{"language" => "cantonese,chinese, ,", "codec" => "unknown"})
        )

      assert b.language == "cantonese, chinese"
      assert b.codec == nil

      assert Broadcast.from_directory(directory_entry(%{"language" => " , "})).language == nil
    end

    test "detects HLS streams" do
      b =
        Broadcast.from_directory(
          directory_entry(%{"url_resolved" => "https://x.example/live/index.m3u8?t=1"})
        )

      assert b.hls?
    end
  end

  describe "from_client/1" do
    test "round-trips through to_client/1" do
      b = Broadcast.from_directory(directory_entry(%{}))
      json = b |> Broadcast.to_client() |> Jason.encode!() |> Jason.decode!()

      assert {:ok, restored} = Broadcast.from_client(json)
      assert Broadcast.same?(restored, b)
      assert restored.station_id == nil
    end

    test "refuses unsafe or incomplete data" do
      assert :error =
               Broadcast.from_client(%{"name" => "x", "stream_url" => "javascript:alert(1)"})

      assert :error = Broadcast.from_client(%{"stream_url" => "https://ok.example"})
      assert :error = Broadcast.from_client("nope")
    end

    test "drops a malformed uuid" do
      {:ok, b} =
        Broadcast.from_client(%{
          "name" => "x",
          "stream_url" => "https://a.example",
          "uuid" => "<script>"
        })

      assert b.uuid == nil
    end
  end

  test "key/1 is stable and DOM-safe" do
    b = Broadcast.from_directory(directory_entry(%{"stationuuid" => nil}))
    assert Broadcast.key(b) == Broadcast.key(b)
    assert Broadcast.key(b) =~ ~r/^s-[0-9a-f]{16}$/
  end

  test "spec/1 summarises codec and bitrate" do
    assert Broadcast.spec(%Broadcast{name: "a", stream_url: "u", codec: "MP3", bitrate: 128}) ==
             "MP3 · 128 kbps"

    assert Broadcast.spec(%Broadcast{name: "a", stream_url: "u"}) == "Stream"
  end

  test "Sanitize.like_pattern/1 escapes wildcards" do
    assert Sanitize.like_pattern("50%_off\\") == "%50\\%\\_off\\\\%"
  end
end
