defmodule HamWeb.PlayerLiveTest do
  # SQLite allows one writer at a time; tests that write run serially.
  use HamWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ham.RadioFixtures

  alias Ham.Radio

  setup %{conn: conn} do
    # Streams in these tests carry no ICY metadata unless a test says so.
    Req.Test.stub(Ham.Radio.Icy, &Plug.Conn.send_resp(&1, 200, ""))

    {:ok,
     conn: put_connect_params(conn, %{"tab" => "test-tab-#{System.unique_integer([:positive])}"})}
  end

  defp open_shelf(conn) do
    {:ok, view, _html} = live(conn, ~p"/")
    {view, find_live_child(view, "wireless")}
  end

  test "starts in standby and never autoplays", %{conn: conn} do
    {_view, player} = open_shelf(conn)

    assert has_element?(player, "#wireless-station", "Nothing tuned in yet")
    assert has_element?(player, "#wireless-toggle[disabled]")
  end

  test "restores the last station in standby only", %{conn: conn} do
    {_view, player} = open_shelf(conn)

    render_hook(player, "restore", %{
      "station" => %{"name" => "Remembered", "stream_url" => "https://r.example/s.mp3"}
    })

    assert has_element?(player, "#wireless-station", "Remembered")
    assert has_element?(player, "#wireless-status[data-status='idle']")
    refute_push_event(player, "radio:play", %{})
  end

  test "ignores restore data that isn't a safe stream", %{conn: conn} do
    {_view, player} = open_shelf(conn)

    render_hook(player, "restore", %{
      "station" => %{"name" => "Bad", "stream_url" => "javascript:x"}
    })

    assert has_element?(player, "#wireless-station", "Nothing tuned in yet")
  end

  test "a row on the shelf tunes the set, and the row lights up when on air", %{conn: conn} do
    station = station_fixture(%{"name" => "Evening Teahouse"})
    {view, player} = open_shelf(conn)

    view |> element("#tune-#{station.id}") |> render_click()

    assert_push_event(player, "radio:play", %{tune: 1, station: %{name: "Evening Teahouse"}})
    assert has_element?(player, "#wireless-station", "Evening Teahouse")
    assert has_element?(player, "#wireless-status[data-status='tuning']")

    render_hook(player, "status", %{"tune" => 1, "status" => "playing"})
    assert has_element?(player, "#wireless-status", "On air")
    assert has_element?(view, "#stations-#{station.id}.is-live")
    assert has_element?(view, "#stat-set", "On air")

    # Clicking the same row again stops it.
    view |> element("#tune-#{station.id}") |> render_click()
    assert_push_event(player, "radio:stop", %{tune: 2})
    refute has_element?(view, "#stations-#{station.id}.is-live")
  end

  test "shows the track title read from the stream", %{conn: conn} do
    station = station_fixture()
    title = "StreamTitle='Liu Fang - Silk Road';"
    block = <<div(byte_size(title) + 15, 16)>> <> title

    block =
      block <> :binary.copy(<<0>>, (byte_size(block) - 1) |> then(&(div(&1 + 15, 16) * 16 - &1)))

    Req.Test.stub(Ham.Radio.Icy, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("icy-metaint", "4")
      |> Plug.Conn.send_resp(200, "abcd" <> block)
    end)

    {view, player} = open_shelf(conn)
    view |> element("#tune-#{station.id}") |> render_click()
    render_hook(player, "status", %{"tune" => 1, "status" => "playing"})
    render_async(player)

    assert has_element?(player, "#wireless-track", "Liu Fang - Silk Road")
  end

  test "late reports from an old stream are ignored", %{conn: conn} do
    a = station_fixture(%{"name" => "A"})
    b = station_fixture(%{"name" => "B"})
    {view, player} = open_shelf(conn)

    view |> element("#tune-#{a.id}") |> render_click()
    view |> element("#tune-#{b.id}") |> render_click()
    assert_push_event(player, "radio:play", %{tune: 2})

    # The first stream's teardown reports "stopped" with its old tune number.
    render_hook(player, "status", %{"tune" => 1, "status" => "stopped"})
    assert has_element?(player, "#wireless-status[data-status='tuning']")

    render_hook(player, "status", %{"tune" => 2, "status" => "bogus"})
    assert has_element?(player, "#wireless-status[data-status='tuning']")
  end

  test "shows the reason when the signal is lost", %{conn: conn} do
    station = station_fixture()
    {view, player} = open_shelf(conn)

    view |> element("#tune-#{station.id}") |> render_click()
    render_hook(player, "status", %{"tune" => 1, "status" => "error", "error" => "Gone quiet."})

    assert has_element?(player, "#wireless-status[data-status='error']", "Gone quiet.")
  end

  test "records a play for kept stations", %{conn: conn} do
    station = station_fixture()
    {view, player} = open_shelf(conn)

    view |> element("#tune-#{station.id}") |> render_click()
    # The tune travels page -> player over PubSub; wait for the player to handle it.
    _ = :sys.get_state(player.pid)
    assert Radio.get_station!(station.id).play_count == 1
  end

  test "steps through the shelf", %{conn: conn} do
    older = station_fixture(%{"name" => "Older"})
    _newer = station_fixture(%{"name" => "Newer"})
    {_view, player} = open_shelf(conn)

    player |> element("#wireless-next") |> render_click()
    assert has_element?(player, "#wireless-station", "Newer")

    player |> element("#wireless-next") |> render_click()
    assert has_element?(player, "#wireless-station", "Older")
    assert Radio.get_station!(older.id).play_count == 1
  end

  test "the heart keeps the station on air", %{conn: conn} do
    {view, player} = open_shelf(conn)

    render_hook(player, "restore", %{
      "station" => %{"name" => "Passing By", "stream_url" => "https://p.example/s.mp3"}
    })

    player |> element("#wireless-keep") |> render_click()
    assert has_element?(player, "#wireless-keep.is-kept")
    assert render(view) =~ "Passing By"

    player |> element("#wireless-keep") |> render_click()
    refute has_element?(player, "#wireless-keep.is-kept")
    assert Radio.list_stations() == []
  end

  describe "the finder" do
    test "finds stations on the shelf and on the world dial", %{conn: conn} do
      station_fixture(%{"name" => "Teahouse Nights"})
      stub_directory([directory_entry(%{"name" => "Tea FM"})])
      {_view, player} = open_shelf(conn)

      render_hook(player, "finder:open", %{})
      assert has_element?(player, "#finder")

      player |> form("#finder-form", %{"q" => "tea"}) |> render_change()
      assert has_element?(player, "#finder-results", "Teahouse Nights")

      render_async(player)
      assert has_element?(player, "#finder-results", "Tea FM")

      player |> element("#finder-results button", "Tea FM") |> render_click()
      refute has_element?(player, "#finder")
      assert has_element?(player, "#wireless-station", "Tea FM")
    end

    test "Enter searches the whole world dial", %{conn: conn} do
      {_view, player} = open_shelf(conn)
      render_hook(player, "finder:open", %{})

      player |> form("#finder-form", %{"q" => "guqin"}) |> render_submit()
      assert_redirect(player, ~p"/discover?q=guqin")
    end
  end
end
