defmodule Ham.RadioTest do
  # SQLite allows one writer at a time; tests that write run serially.
  use Ham.DataCase, async: false

  import Ham.RadioFixtures

  alias Ham.Radio
  alias Ham.Radio.Broadcast
  alias Ham.Radio.Station

  describe "create_station/1" do
    test "normalizes the form input" do
      {:ok, station} =
        Radio.create_station(%{
          "name" => "  Evening Teahouse ",
          "stream_url" => " https://tea.example/live.aac ",
          "country_code" => "cn",
          "tags" => "Guzheng, TEA,, guzheng , evening"
        })

      assert station.name == "Evening Teahouse"
      assert station.stream_url == "https://tea.example/live.aac"
      assert station.country_code == "CN"
      assert station.tags == "guzheng, tea, evening"
    end

    test "requires a name and an http(s) stream" do
      assert {:error, cs} = Radio.create_station(%{"name" => "", "stream_url" => "ftp://x"})
      assert %{name: ["can't be blank"], stream_url: [_]} = errors_on(cs)
    end

    test "never casts programmatic fields from input" do
      {:ok, station} =
        Radio.create_station(%{
          "name" => "Sneaky",
          "stream_url" => "https://a.example/s",
          "play_count" => 99,
          "station_uuid" => "forged"
        })

      assert station.play_count == 0
      assert station.station_uuid == nil
    end

    test "keeps each stream only once" do
      station_fixture(%{"stream_url" => "https://dup.example/s"})

      assert {:error, cs} =
               Radio.create_station(%{"name" => "Again", "stream_url" => "https://dup.example/s"})

      assert %{stream_url: ["is already on your shelf"]} = errors_on(cs)
    end

    test "announces the change" do
      Radio.subscribe()
      station_fixture()
      assert_receive :shelf_changed
    end
  end

  describe "list_stations/1" do
    test "puts pinned stations first, then the newest" do
      a = station_fixture(%{"name" => "A"})
      b = station_fixture(%{"name" => "B"})
      c = station_fixture(%{"name" => "C", "pinned" => true})

      assert Enum.map(Radio.list_stations(), & &1.id) == [c.id, b.id, a.id]
    end

    test "can sort by name and by recent play" do
      z = station_fixture(%{"name" => "zither hour"})
      a = station_fixture(%{"name" => "Autumn"})

      assert Enum.map(Radio.list_stations(sort: "name"), & &1.id) == [a.id, z.id]

      {:ok, _} = Radio.record_play(Broadcast.from_station(z))
      assert [%{id: first} | _] = Radio.list_stations(sort: "recent")
      assert first == z.id
    end
  end

  test "filter_stations/3 matches text across fields and exact tags" do
    tea = station_fixture(%{"name" => "Tea Room", "tags" => "guzheng", "note" => "Sunday"})
    jazz = station_fixture(%{"name" => "Cellar", "tags" => "jazz", "country" => "France"})
    all = [tea, jazz]

    assert Radio.filter_stations(all, "sunday", nil) == [tea]
    assert Radio.filter_stations(all, "FRANCE", nil) == [jazz]
    assert Radio.filter_stations(all, "", "jazz") == [jazz]
    assert Radio.filter_stations(all, nil, nil) == all
  end

  test "top_tags/1 counts tags across stations" do
    station_fixture(%{"tags" => "guzheng, tea"})
    station_fixture(%{"tags" => "guzheng"})

    assert [{"guzheng", 2}, {"tea", 1}] = Radio.top_tags(Radio.list_stations())
  end

  describe "toggle_kept/1" do
    test "keeps a directory station, then lets it go" do
      b = broadcast_fixture()

      assert {:ok, :kept, %Station{} = s} = Radio.toggle_kept(b)
      assert s.station_uuid == b.uuid
      assert s.tags == "chinese, traditional, guzheng"
      assert Radio.kept?(Radio.shelf_index(), b)

      assert {:ok, :released, _} = Radio.toggle_kept(b)
      refute Radio.kept?(Radio.shelf_index(), b)
    end

    test "matches a hand-added station by its stream URL" do
      b = broadcast_fixture()
      station_fixture(%{"stream_url" => b.stream_url})

      assert Radio.kept?(Radio.shelf_index(), b)
      assert {:ok, :released, _} = Radio.toggle_kept(b)
      assert Radio.list_stations() == []
    end
  end

  test "restore_station/1 brings a station back exactly as it was" do
    station = station_fixture(%{"pinned" => true, "note" => "for rain"})
    {:ok, deleted} = Radio.delete_station(station)

    assert {:ok, restored} = Radio.restore_station(deleted)
    assert restored.id != station.id

    assert {restored.pinned, restored.note, restored.inserted_at} ==
             {true, "for rain", station.inserted_at}
  end

  test "toggle_pin/1 flips the pin" do
    station = station_fixture()
    assert {:ok, %{pinned: true}} = Radio.toggle_pin(station)
  end

  test "record_play/1 ignores stations that aren't kept" do
    assert :ok = Radio.record_play(broadcast_fixture())
  end
end
