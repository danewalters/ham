defmodule Ham.RadioFixtures do
  @moduledoc "Test helpers for creating stations and directory payloads."

  alias Ham.Radio.Broadcast

  def station_fixture(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    {:ok, station} =
      attrs
      |> Enum.into(%{
        "name" => "Station #{n}",
        "stream_url" => "https://streams.example/#{n}.mp3",
        "country" => "China",
        "country_code" => "CN",
        "tags" => "guzheng, tea"
      })
      |> Ham.Radio.create_station()

    station
  end

  @doc "A raw Radio Browser station object, as the API returns it."
  def directory_entry(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Map.merge(
      %{
        "stationuuid" =>
          "9617a958-0601-11e8-ae97-" <>
            (n |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(12, "0")),
        "name" => "Hangzhou Evening #{n}",
        "url" => "http://radio.example/#{n}",
        "url_resolved" => "https://radio.example/#{n}.mp3",
        "homepage" => "https://radio.example",
        "favicon" => "https://radio.example/icon.png",
        "country" => "China",
        "countrycode" => "CN",
        "language" => "chinese",
        "tags" => "chinese,traditional,guzheng",
        "codec" => "MP3",
        "bitrate" => 128,
        "votes" => 4200,
        "hls" => 0
      },
      attrs
    )
  end

  def broadcast_fixture(attrs \\ %{}),
    do: attrs |> directory_entry() |> Broadcast.from_directory()

  @doc "Stubs the Radio Browser search endpoint with `entries`."
  def stub_directory(entries) do
    Req.Test.stub(Ham.Radio.Directory, fn conn ->
      case conn.request_path do
        "/json/countries" ->
          Req.Test.json(conn, [
            %{"iso_3166_1" => "CN", "name" => "China", "stationcount" => 812},
            %{"iso_3166_1" => "JP", "name" => "Japan", "stationcount" => 650}
          ])

        _ ->
          Req.Test.json(conn, entries)
      end
    end)
  end
end
