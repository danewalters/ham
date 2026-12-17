defmodule HamWeb.DiscoverLiveTest do
  # SQLite allows one writer at a time; tests that write run serially.
  use HamWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ham.RadioFixtures

  alias Ham.Radio
  alias Ham.Radio.Broadcast

  setup %{conn: conn} do
    {:ok,
     conn: put_connect_params(conn, %{"tab" => "test-tab-#{System.unique_integer([:positive])}"})}
  end

  test "lists stations from the directory", %{conn: conn} do
    entry = directory_entry(%{"name" => "West Lake Radio"})
    stub_directory([entry])

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)

    b = Broadcast.from_directory(entry)
    assert has_element?(view, "#dial-#{Broadcast.key(b)}", "West Lake Radio")
    assert has_element?(view, "#stat-listed", "1")
    assert has_element?(view, "#dial-country-select option[value='CN']")
  end

  test "keeps and releases a station", %{conn: conn} do
    entry = directory_entry(%{"name" => "Keep Me"})
    stub_directory([entry])
    key = entry |> Broadcast.from_directory() |> Broadcast.key()

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)

    view |> element("#keep-#{key}") |> render_click()
    assert has_element?(view, "#keep-#{key}.is-kept", "Kept")
    assert [%{name: "Keep Me"}] = Radio.list_stations()

    view |> element("#keep-#{key}") |> render_click()
    refute has_element?(view, "#keep-#{key}.is-kept")
    assert Radio.list_stations() == []
  end

  test "filters live in the URL", %{conn: conn} do
    test_pid = self()

    Req.Test.stub(Ham.Radio.Directory, fn conn ->
      send(test_pid, {:query, conn.request_path, URI.decode_query(conn.query_string)})
      Req.Test.json(conn, [])
    end)

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)

    view |> element("#dial-mood-chinese") |> render_click()
    assert_patch(view, ~p"/discover?tag=chinese")
    render_async(view)
    assert_received {:query, "/json/stations/search", %{"tag" => "chinese"}}

    view |> element("#dial-place-cn") |> render_click()
    assert_patch(view, ~p"/discover?country=CN&tag=chinese")

    view |> element("#dial-reset") |> render_click()
    assert_patch(view, ~p"/discover")
  end

  test "shows an empty state when nothing matches", %{conn: conn} do
    stub_directory([])
    {:ok, view, _html} = live(conn, ~p"/discover?q=zzzz")
    render_async(view)

    assert has_element?(view, "#dial-empty-state")
  end

  test "offers a retry when the directory is unreachable", %{conn: conn} do
    Req.Test.stub(Ham.Radio.Directory, &Plug.Conn.send_resp(&1, 503, "down"))

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)
    assert has_element?(view, "#dial-error")

    stub_directory([directory_entry(%{"name" => "Back Again"})])
    view |> element("#dial-retry") |> render_click()
    render_async(view)

    refute has_element?(view, "#dial-error")
    assert render(view) =~ "Back Again"
  end

  test "loads further along the dial", %{conn: conn} do
    page = for i <- 1..30, do: directory_entry(%{"name" => "Page One #{i}"})
    stub_directory(page)

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)
    assert has_element?(view, "#dial-more")

    stub_directory([directory_entry(%{"name" => "Page Two"})])
    view |> element("#dial-more") |> render_click()
    render_async(view)

    assert has_element?(view, "#stat-listed", "31")
    refute has_element?(view, "#dial-more")
  end

  test "tunes the wireless set", %{conn: conn} do
    entry = directory_entry(%{"name" => "Hangzhou Evening"})
    stub_directory([entry])
    key = entry |> Broadcast.from_directory() |> Broadcast.key()

    {:ok, view, _html} = live(conn, ~p"/discover")
    render_async(view)
    player = find_live_child(view, "wireless")

    view |> element("#tune-#{key}") |> render_click()
    assert_push_event(player, "radio:play", %{station: %{name: "Hangzhou Evening"}})
  end
end
