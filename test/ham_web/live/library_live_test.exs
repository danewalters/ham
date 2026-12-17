defmodule HamWeb.LibraryLiveTest do
  # SQLite allows one writer at a time; tests that write run serially.
  use HamWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ham.RadioFixtures

  alias Ham.Radio

  setup %{conn: conn} do
    {:ok,
     conn: put_connect_params(conn, %{"tab" => "test-tab-#{System.unique_integer([:positive])}"})}
  end

  test "an empty shelf invites you to explore", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#shelf-empty-state")
    assert has_element?(view, "#empty-go-dial[href='/discover']")
    refute has_element?(view, "#shelf-toolbar")
  end

  test "lists kept stations with their details", %{conn: conn} do
    station = station_fixture(%{"name" => "Evening Teahouse", "note" => "for rainy days"})
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#stations-#{station.id}", "Evening Teahouse")
    assert has_element?(view, "#stations-#{station.id} .station__sub--note", "for rainy days")
    assert has_element?(view, "#stat-kept", "1")
    assert has_element?(view, "#nav-shelf-count", "1")
  end

  describe "the station sheet" do
    test "adds a station", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/stations/new")
      assert has_element?(view, "#station-sheet")

      assert view
             |> form("#station-form", station: %{name: "Jade Flute", stream_url: "not a url"})
             |> render_change() =~ "must be an http"

      view
      |> form("#station-form",
        station: %{name: "Jade Flute", stream_url: "https://flute.example/live"}
      )
      |> render_submit()

      assert_patch(view, ~p"/")
      refute has_element?(view, "#station-sheet")
      assert [%{name: "Jade Flute"} = station] = Radio.list_stations()
      assert has_element?(view, "#stations-#{station.id}", "Jade Flute")
    end

    test "edits a station", %{conn: conn} do
      station = station_fixture()
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#edit-#{station.id}") |> render_click()
      assert_patch(view, ~p"/stations/#{station}/edit")

      view
      |> form("#station-form", station: %{name: "Renamed", note: "after dinner"})
      |> render_submit()

      assert_patch(view, ~p"/")
      assert has_element?(view, "#stations-#{station.id}", "Renamed")
    end

    test "editing a missing station returns to the shelf", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/", flash: %{"error" => _}}}} =
               live(conn, ~p"/stations/999999/edit")
    end
  end

  test "pins a station to the top", %{conn: conn} do
    first = station_fixture(%{"name" => "First"})
    _second = station_fixture(%{"name" => "Second"})
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#pin-#{first.id}") |> render_click()

    assert has_element?(view, "#pin-#{first.id}.is-active")
    assert [%{id: id} | _] = Radio.list_stations()
    assert id == first.id
  end

  test "deletes with a way back", %{conn: conn} do
    station = station_fixture(%{"name" => "Fleeting"})
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#delete-#{station.id}") |> render_click()
    refute has_element?(view, "#stations-#{station.id}")
    assert has_element?(view, "#undo-toast", "Fleeting")

    view |> element("#undo-delete") |> render_click()
    refute has_element?(view, "#undo-toast")
    assert [%{name: "Fleeting"}] = Radio.list_stations()
    assert render(view) =~ "Fleeting"
  end

  test "filters by text and by tag", %{conn: conn} do
    tea = station_fixture(%{"name" => "Tea Room", "tags" => "guzheng"})
    jazz = station_fixture(%{"name" => "Cellar", "tags" => "jazz"})
    {:ok, view, _html} = live(conn, ~p"/")

    view |> form("#shelf-filter", filter: %{q: "cellar"}) |> render_change()
    assert has_element?(view, "#stations-#{jazz.id}")
    refute has_element?(view, "#stations-#{tea.id}")

    view |> form("#shelf-filter", filter: %{q: "nothing like this"}) |> render_change()
    assert has_element?(view, "#shelf-no-matches")

    view |> element("#shelf-clear-filters") |> render_click()
    view |> element("#shelf-tag-guzheng") |> render_click()
    assert has_element?(view, "#stations-#{tea.id}")
    refute has_element?(view, "#stations-#{jazz.id}")
  end

  test "reloads when the shelf changes elsewhere", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    station = station_fixture(%{"name" => "From another tab"})

    assert render(view) =~ "From another tab"
    assert has_element?(view, "#stations-#{station.id}")
  end
end
