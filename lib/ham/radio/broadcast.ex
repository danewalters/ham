defmodule Ham.Radio.Broadcast do
  @moduledoc """
  Something that can be tuned in: a stream plus the little we know about it.

  Every station shown on screen or handed to the player is a `Broadcast`,
  whether it came from the shelf (`Ham.Radio.Station`), the Radio Browser
  directory, or the browser's localStorage. Constructors sanitize their input,
  so a `Broadcast` always carries a valid http(s) `stream_url`.
  """

  alias Ham.Radio.Sanitize
  alias Ham.Radio.Station

  @enforce_keys [:name, :stream_url]
  defstruct [
    :name,
    :stream_url,
    :uuid,
    :station_id,
    :homepage,
    :favicon,
    :country,
    :country_code,
    :language,
    :codec,
    tags: [],
    bitrate: 0,
    votes: 0,
    hls?: false
  ]

  @type t :: %__MODULE__{}

  @doc "Builds a broadcast from a station on the shelf."
  def from_station(%Station{} = s) do
    %__MODULE__{
      name: s.name,
      stream_url: s.stream_url,
      uuid: s.station_uuid,
      station_id: s.id,
      homepage: s.homepage,
      favicon: s.favicon,
      country: s.country,
      country_code: s.country_code,
      language: s.language,
      codec: s.codec,
      tags: Station.tag_list(s),
      bitrate: s.bitrate || 0,
      hls?: Sanitize.hls_url?(s.stream_url)
    }
  end

  @doc """
  Builds a broadcast from a raw Radio Browser station object.
  Returns `nil` for entries without a name or a playable URL.
  """
  def from_directory(%{} = raw) do
    url = Sanitize.http_url(raw["url_resolved"]) || Sanitize.http_url(raw["url"])
    name = Sanitize.text(raw["name"], 120)

    if url && name do
      %__MODULE__{
        name: name,
        stream_url: url,
        uuid: uuid(raw["stationuuid"]),
        homepage: Sanitize.http_url(raw["homepage"]),
        favicon: Sanitize.http_url(raw["favicon"]),
        country: Sanitize.text(raw["country"], 60),
        country_code: Sanitize.code(raw["countrycode"], 2),
        language: raw["language"] |> Sanitize.text(60) |> list_words(),
        codec: raw["codec"] |> Sanitize.code(12) |> known_codec(),
        tags: Sanitize.tags(raw["tags"], 5),
        bitrate: Sanitize.count(raw["bitrate"]),
        votes: Sanitize.count(raw["votes"]),
        hls?: raw["hls"] in [1, true] or Sanitize.hls_url?(url)
      }
    end
  end

  def from_directory(_), do: nil

  @doc """
  Rebuilds a broadcast from the map the browser stored in localStorage.
  Everything is re-validated; `station_id` is never trusted from the client.
  """
  def from_client(%{} = params) do
    with url when is_binary(url) <- Sanitize.http_url(params["stream_url"]),
         name when is_binary(name) <- Sanitize.text(params["name"], 120) do
      {:ok,
       %__MODULE__{
         name: name,
         stream_url: url,
         uuid: uuid(params["uuid"]),
         homepage: Sanitize.http_url(params["homepage"]),
         favicon: Sanitize.http_url(params["favicon"]),
         country: Sanitize.text(params["country"], 60),
         country_code: Sanitize.code(params["country_code"], 2),
         codec: Sanitize.code(params["codec"], 12),
         tags: Sanitize.tags(params["tags"], 5),
         bitrate: Sanitize.count(params["bitrate"]),
         hls?: params["hls"] == true or Sanitize.hls_url?(url)
       }}
    else
      _ -> :error
    end
  end

  def from_client(_), do: :error

  @doc "The JSON-safe map sent to the audio hook (and kept in localStorage)."
  def to_client(%__MODULE__{} = b) do
    %{
      name: b.name,
      stream_url: b.stream_url,
      uuid: b.uuid,
      homepage: b.homepage,
      favicon: b.favicon,
      country: b.country,
      country_code: b.country_code,
      codec: b.codec,
      tags: b.tags,
      bitrate: b.bitrate,
      hls: b.hls?
    }
  end

  @doc """
  A stable, DOM-safe key. Directory stations are keyed by their Radio Browser
  UUID; anything else by a hash of its stream URL.
  """
  def key(%__MODULE__{uuid: uuid}) when is_binary(uuid), do: "u-" <> uuid

  def key(%__MODULE__{stream_url: url}) do
    "s-" <> (:crypto.hash(:sha256, url) |> Base.encode16(case: :lower) |> binary_part(0, 16))
  end

  @doc "True when both refer to the same station (same UUID or same stream)."
  def same?(%__MODULE__{} = a, %__MODULE__{} = b) do
    (is_binary(a.uuid) and a.uuid == b.uuid) or a.stream_url == b.stream_url
  end

  def same?(_, _), do: false

  @doc ~S|"MP3 · 128 kbps", "AAC", "HLS" or "Stream".|
  def spec(%__MODULE__{} = b) do
    codec = b.codec || if(b.hls?, do: "HLS")
    rate = if b.bitrate > 0, do: "#{b.bitrate} kbps"

    case Enum.reject([codec, rate], &is_nil/1) do
      [] -> "Stream"
      parts -> Enum.join(parts, " · ")
    end
  end

  # "cantonese,chinese" → "cantonese, chinese"
  defp list_words(nil), do: nil

  defp list_words(text) do
    case text
         |> String.split(",", trim: true)
         |> Enum.map(&String.trim/1)
         |> Enum.reject(&(&1 == "")) do
      [] -> nil
      words -> Enum.join(words, ", ")
    end
  end

  defp known_codec("UNKNOWN"), do: nil
  defp known_codec(codec), do: codec

  @doc "Where the station broadcasts from, for subtitles."
  def origin(%__MODULE__{country: nil, country_code: nil}), do: "Somewhere on the air"
  def origin(%__MODULE__{country: nil, country_code: code}), do: code
  def origin(%__MODULE__{country: country}), do: country

  defp uuid(value) do
    case Sanitize.text(value, 64) do
      nil -> nil
      v -> if Regex.match?(~r/^[A-Za-z0-9-]+$/, v), do: String.downcase(v)
    end
  end
end
