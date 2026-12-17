defmodule Ham.Radio.Icy do
  @moduledoc """
  Reads the "now playing" title from Icecast / Shoutcast streams.

  The request asks for in-band metadata (`Icy-MetaData: 1`). The server then
  interleaves a metadata block after every `icy-metaint` audio bytes. We
  discard audio bytes as they arrive, read exactly one metadata block, and
  halt the download.
  """

  alias Ham.Radio.Sanitize

  @max_metaint 64 * 1024
  @placeholders ["", "-", "unknown", "n/a", "na", "none", "null", "stream", "live"]

  @doc """
  Returns `{:ok, title}`, `{:ok, nil}` when the stream carries no title,
  or `{:error, reason}`.
  """
  def now_playing(url) do
    cond do
      not Sanitize.http_url?(url) -> {:ok, nil}
      Sanitize.hls_url?(url) -> {:ok, nil}
      true -> probe(url)
    end
  end

  defp probe(url) do
    opts =
      [
        url: url,
        headers: [{"icy-metadata", "1"}, {"user-agent", "Ham/1.0 (personal radio)"}],
        connect_options: [timeout: 4_000],
        receive_timeout: 6_000,
        retry: false,
        decode_body: false,
        compressed: false,
        into: &collect/2
      ]
      |> Keyword.merge(Application.get_env(:ham, :icy_req, []))

    case Req.get(opts) do
      {:ok, %Req.Response{status: status} = resp} when status in 200..299 ->
        case Req.Response.get_private(resp, :icy) do
          {:done, title} -> {:ok, title}
          _ -> {:ok, nil}
        end

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Streaming state, kept in the response's private map:
  #   {:skip, bytes_left}           – still discarding audio
  #   {:meta, buffer}               – collecting the metadata block
  #   {:done, title | nil}          – finished
  defp collect({:data, data}, {req, resp}) do
    state = Req.Response.get_private(resp, :icy) || initial_state(resp)

    case step(state, data) do
      {:done, _} = done -> {:halt, {req, Req.Response.put_private(resp, :icy, done)}}
      next -> {:cont, {req, Req.Response.put_private(resp, :icy, next)}}
    end
  end

  defp initial_state(resp) do
    with [value | _] <- Req.Response.get_header(resp, "icy-metaint"),
         {metaint, ""} when metaint > 0 and metaint <= @max_metaint <-
           Integer.parse(String.trim(value)) do
      {:skip, metaint}
    else
      _ -> {:done, nil}
    end
  end

  @doc false
  # Advances the parser with a new chunk of bytes. Public for testing.
  def step({:done, _} = done, _data), do: done

  def step({:skip, left}, data) when byte_size(data) < left do
    {:skip, left - byte_size(data)}
  end

  def step({:skip, left}, data) do
    <<_audio::binary-size(^left), rest::binary>> = data
    step({:meta, <<>>}, rest)
  end

  def step({:meta, buffer}, data) do
    case buffer <> data do
      <<len, rest::binary>> when byte_size(rest) >= len * 16 ->
        {:done, parse_title(binary_part(rest, 0, len * 16))}

      partial ->
        {:meta, partial}
    end
  end

  @doc """
  Extracts the `StreamTitle` from a raw metadata block, or `nil`.
  """
  def parse_title(block) when is_binary(block) do
    text = block |> String.trim_trailing(<<0>>) |> to_utf8()

    with [_, raw] <-
           Regex.run(~r/StreamTitle='(.*?)';/s, text) || Regex.run(~r/StreamTitle='(.*)'/s, text),
         title = raw |> String.replace(~r/\s+/, " ") |> String.trim() |> String.slice(0, 160),
         false <- String.downcase(title) in @placeholders do
      title
    else
      _ -> nil
    end
  end

  defp to_utf8(bytes) do
    if String.valid?(bytes), do: bytes, else: :unicode.characters_to_binary(bytes, :latin1)
  end
end
