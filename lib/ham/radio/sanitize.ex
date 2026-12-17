defmodule Ham.Radio.Sanitize do
  @moduledoc """
  Small, pure helpers for cleaning untrusted station data, whether it comes
  from a form, the Radio Browser API or the browser's localStorage.
  """

  @doc "Trims a string; blank strings and non-strings become `nil`."
  def text(value, max \\ nil)

  def text(value, max) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed when is_integer(max) -> String.slice(trimmed, 0, max)
      trimmed -> trimmed
    end
  end

  def text(_value, _max), do: nil

  @doc "Returns the URL if it is an absolute http(s) URL with a host, otherwise `nil`."
  def http_url(value) do
    with url when is_binary(url) <- text(value),
         %URI{scheme: scheme, host: host} when scheme in ~w(http https) and host not in [nil, ""] <-
           URI.parse(url) do
      url
    else
      _ -> nil
    end
  end

  @doc "True when `value` is an absolute http(s) URL."
  def http_url?(value), do: not is_nil(http_url(value))

  @doc "True when the URL points at an HLS playlist."
  def hls_url?(url) when is_binary(url) do
    url
    |> URI.parse()
    |> Map.get(:path, "")
    |> to_string()
    |> String.downcase()
    |> String.ends_with?(".m3u8")
  end

  def hls_url?(_), do: false

  @doc "Uppercase ISO-style code (country, codec), trimmed to `max` characters."
  def code(value, max) do
    case text(value) do
      nil -> nil
      code -> code |> String.upcase() |> String.slice(0, max)
    end
  end

  @doc "Parses a non-negative integer, defaulting to 0."
  def count(value) when is_integer(value) and value >= 0, do: value

  def count(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, _} when n >= 0 -> n
      _ -> 0
    end
  end

  def count(_), do: 0

  @doc """
  Splits a comma separated tag string into a clean list: trimmed, lowercase,
  de-duplicated, each at most 24 characters, at most `max` tags.
  """
  def tags(value, max \\ 8)

  def tags(value, max) when is_binary(value) do
    value
    |> String.split([",", ";", "，"])
    |> Enum.map(&(&1 |> String.trim() |> String.downcase() |> String.slice(0, 24)))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(max)
  end

  def tags(value, max) when is_list(value), do: value |> Enum.join(",") |> tags(max)
  def tags(_value, _max), do: []

  @doc "Escapes `%`, `_` and `\\` for use inside a SQL LIKE pattern."
  def like_pattern(term) do
    escaped =
      term
      |> String.replace("\\", "\\\\")
      |> String.replace("%", "\\%")
      |> String.replace("_", "\\_")

    "%#{escaped}%"
  end
end
