defmodule Ham.Radio.IcyTest do
  use ExUnit.Case, async: true

  alias Ham.Radio.Icy

  defp meta_block(text) do
    padded_len = div(byte_size(text) + 15, 16) * 16
    <<div(padded_len, 16)>> <> text <> :binary.copy(<<0>>, padded_len - byte_size(text))
  end

  defp stub_stream(metaint, chunks) do
    Req.Test.stub(Icy, fn conn ->
      conn =
        conn
        |> Plug.Conn.put_resp_header("icy-metaint", to_string(metaint))
        |> Plug.Conn.send_chunked(200)

      Enum.reduce(chunks, conn, fn chunk, conn ->
        {:ok, conn} = Plug.Conn.chunk(conn, chunk)
        conn
      end)
    end)
  end

  test "reads the title after skipping the audio bytes" do
    audio = :binary.copy(<<0xFF>>, 64)
    stub_stream(64, [audio <> meta_block("StreamTitle='Guo Yazhi - Spring River';StreamUrl='';")])

    assert {:ok, "Guo Yazhi - Spring River"} = Icy.now_playing("https://stream.example/live")
  end

  test "handles a metadata block split across chunks" do
    block = meta_block("StreamTitle='Moonlight over the Lotus Pond';")
    {a, b} = String.split_at(block, 5)
    stub_stream(10, [<<1, 2, 3>>, <<4, 5, 6, 7, 8, 9, 10>> <> a, b])

    assert {:ok, "Moonlight over the Lotus Pond"} = Icy.now_playing("https://stream.example/live")
  end

  test "returns nil when the stream has no ICY metadata" do
    Req.Test.stub(Icy, &Plug.Conn.send_resp(&1, 200, "just audio"))
    assert {:ok, nil} = Icy.now_playing("https://stream.example/live")
  end

  test "never probes HLS playlists or bad URLs" do
    Req.Test.stub(Icy, fn _conn -> flunk("should not be requested") end)
    assert {:ok, nil} = Icy.now_playing("https://stream.example/live.m3u8")
    assert {:ok, nil} = Icy.now_playing("file:///etc/passwd")
  end

  test "reports HTTP errors" do
    Req.Test.stub(Icy, &Plug.Conn.send_resp(&1, 404, ""))
    assert {:error, {:http_status, 404}} = Icy.now_playing("https://stream.example/gone")
  end

  describe "parse_title/1" do
    test "allows apostrophes inside the title" do
      assert Icy.parse_title("StreamTitle='Rock 'n' Roll';") == "Rock 'n' Roll"
    end

    test "ignores placeholder titles" do
      assert Icy.parse_title("StreamTitle=' - ';") == nil
      assert Icy.parse_title("StreamTitle='';") == nil
      assert Icy.parse_title("nothing here") == nil
    end

    test "decodes latin-1 bytes" do
      assert Icy.parse_title(<<"StreamTitle='Caf", 0xE9, "';">>) == "Café"
    end
  end
end
