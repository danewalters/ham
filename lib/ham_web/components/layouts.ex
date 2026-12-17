defmodule HamWeb.Layouts do
  @moduledoc """
  The application shell: masthead, page, colophon, and the sticky wireless
  set (`HamWeb.PlayerLive`) that keeps playing between pages.
  """
  use HamWeb, :html

  embed_templates "layouts/*"

  @doc """
  Renders the page shell.

      <Layouts.app flash={@flash} socket={@socket} tab={@tab} section={:shelf} shelf_count={3}>
        ...
      </Layouts.app>
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :socket, :any, required: true, doc: "the page socket, used to mount the wireless set"
  attr :tab, :string, default: nil, doc: "this browser tab's id, handed to the wireless set"
  attr :section, :atom, required: true, values: [:shelf, :dial]
  attr :shelf_count, :integer, default: nil

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="shell">
      <header class="masthead" id="masthead">
        <div class="wrap masthead__row">
          <.link navigate={~p"/"} class="brand" id="brand">
            <span class="seal" aria-hidden="true">
              <span>H</span>
            </span>
            <span class="brand__words">
              <span class="brand__name">Ham</span>
              <span class="brand__tag">the slow wireless</span>
            </span>
          </.link>

          <nav class="sections" aria-label="Sections">
            <.link
              navigate={~p"/"}
              id="nav-shelf"
              class={["sections__link", @section == :shelf && "is-current"]}
              aria-current={@section == :shelf && "page"}
            >
              The Shelf
              <span :if={@shelf_count} class="sections__count" id="nav-shelf-count">
                {@shelf_count}
              </span>
            </.link>
            <.link
              navigate={~p"/discover"}
              id="nav-dial"
              class={["sections__link", @section == :dial && "is-current"]}
              aria-current={@section == :dial && "page"}
            >
              World Dial
            </.link>
          </nav>

          <div class="masthead__tools">
            <button
              type="button"
              id="open-finder"
              class="finder-pill"
              phx-click={JS.dispatch("ham:finder")}
              aria-label="Find a station"
            >
              <.icon name="hero-magnifying-glass-micro" class="size-4" />
              <span class="finder-pill__text">Find a station</span>
              <kbd class="kbd finder-pill__kbd">⌘K</kbd>
            </button>
            <.button navigate={~p"/stations/new"} variant="primary" size="sm" id="nav-add-station">
              <.icon name="hero-plus-micro" class="size-4" />
              <span class="hidden sm:inline">Add station</span>
            </.button>
            <.theme_toggle />
          </div>
        </div>
      </header>

      <main class="wrap page" id="page">
        {render_slot(@inner_block)}
      </main>

      <footer class="colophon">
        <div class="wrap colophon__inner">
          <p class="colophon__mark">Ham &mdash; a slow wireless for unhurried hours.</p>
          <p>
            Your shelf is kept in a local SQLite ledger. The world dial is a gift of the
            <a href="https://www.radio-browser.info" target="_blank" rel="noopener noreferrer">
              Radio Browser
            </a>
            community. Nothing plays until you ask.
          </p>
          <p class="colophon__keys">
            <kbd class="kbd">⌘K</kbd>
            find &nbsp;·&nbsp; <kbd class="kbd">Space</kbd>
            play / pause &nbsp;·&nbsp; <kbd class="kbd">Esc</kbd> close
          </p>
        </div>
      </footer>
    </div>

    {live_render(@socket, HamWeb.PlayerLive, id: "wireless", sticky: true, session: %{"tab" => @tab})}

    <.flash_group flash={@flash} />
    """
  end

  @doc "Shows the flash group with standard titles and content."
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="note-stack" aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title="The line has gone quiet"
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Reconnecting
        <.icon name="hero-arrow-path-micro" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title="Something went wrong in the back room"
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Reconnecting
        <.icon name="hero-arrow-path-micro" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Switches between Daylight (rice paper) and Lamplight (night tea room).
  Only the button for the *other* theme is visible; see `root.html.heex`.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="theme-toggle">
      <button
        type="button"
        id="theme-lamplight"
        class="icon-btn theme-toggle__to-dark"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        title="Lamplight"
        aria-label="Switch to lamplight theme"
      >
        <.icon name="hero-moon-micro" class="size-4" />
      </button>
      <button
        type="button"
        id="theme-daylight"
        class="icon-btn theme-toggle__to-light"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        title="Daylight"
        aria-label="Switch to daylight theme"
      >
        <.icon name="hero-sun-micro" class="size-4" />
      </button>
    </div>
    """
  end
end
