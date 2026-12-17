defmodule HamWeb.PlayerLive do
  @moduledoc """
  The wireless set: a sticky LiveView that lives at the bottom of every page
  and keeps playing while you move between them.

  It is the single owner of playback state. Pages ask it to tune via
  `HamWeb.Tuner`; it drives the `Receiver` audio hook with `radio:play` /
  `radio:stop` events and announces what is on air back to the pages.

  Every tune (and every stop) gets a new `tune` number that the hook echoes
  in its status reports. Reports carrying an old number – a late `pause` or
  `error` from the previous stream – are ignored, so they can never clobber
  the state of the stream that replaced it.

  Nothing ever plays on page load: a station remembered from the last visit
  is restored in standby, and only a click (or Space) starts it.
  """
  use HamWeb, :live_view

  import HamWeb.StationComponents

  alias Ham.Radio
  alias Ham.Radio.Broadcast
  alias Ham.Radio.Icy
  alias Ham.Radio.Sanitize
  alias HamWeb.Tuner

  @icy_every :timer.seconds(25)
  @client_statuses %{
    "tuning" => :tuning,
    "playing" => :playing,
    "stopped" => :stopped,
    "error" => :error
  }

  @impl true
  def mount(_params, session, socket) do
    tab = Tuner.tab_id(socket, session)

    if connected?(socket) do
      Tuner.subscribe(tab)
      Radio.subscribe()
    end

    socket =
      socket
      |> assign(
        tab: tab,
        station: nil,
        status: :idle,
        error: nil,
        track: nil,
        tune: 0,
        icy: nil,
        shelf: Radio.shelf_index(),
        finder: closed_finder()
      )
      |> announce()

    {:ok, socket}
  end

  ## Messages from pages

  @impl true
  def handle_info({:tune, %Broadcast{} = b}, socket) do
    if live?(socket) and Broadcast.same?(socket.assigns.station, b) do
      {:noreply, stop(socket)}
    else
      {:noreply, tune(socket, b)}
    end
  end

  def handle_info(:hello, socket), do: {:noreply, announce(socket)}

  def handle_info({:on_air, _}, socket), do: {:noreply, socket}

  def handle_info(:shelf_changed, socket) do
    station = socket.assigns.station && with_shelf_id(socket.assigns.station)
    {:noreply, assign(socket, shelf: Radio.shelf_index(), station: station)}
  end

  def handle_info({:icy_tick, tune}, %{assigns: %{tune: tune, icy: tune}} = socket) do
    if socket.assigns.status == :playing do
      {:noreply, start_icy(socket)}
    else
      {:noreply, assign(socket, :icy, nil)}
    end
  end

  def handle_info({:icy_tick, _stale}, socket), do: {:noreply, socket}

  ## Events from the Receiver hook

  @impl true
  def handle_event("restore", %{"station" => params}, %{assigns: %{station: nil}} = socket) do
    case Broadcast.from_client(params) do
      {:ok, b} ->
        {:noreply, socket |> assign(station: with_shelf_id(b), status: :idle) |> announce()}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("restore", _params, socket), do: {:noreply, socket}

  def handle_event("status", %{"tune" => tune, "status" => status} = params, socket) do
    with true <- tune == socket.assigns.tune,
         {:ok, status} <- Map.fetch(@client_statuses, status) do
      error = if status == :error, do: Sanitize.text(params["error"], 200)

      {:noreply,
       socket
       |> assign(status: status, error: error)
       |> announce()
       |> maybe_start_icy()}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("track", %{"tune" => tune, "title" => title}, socket) do
    if tune == socket.assigns.tune and socket.assigns.status == :playing do
      {:noreply, assign(socket, :track, Sanitize.text(title, 160) || socket.assigns.track)}
    else
      {:noreply, socket}
    end
  end

  ## Controls

  def handle_event("toggle", _params, socket) do
    cond do
      is_nil(socket.assigns.station) -> {:noreply, socket}
      live?(socket) -> {:noreply, stop(socket)}
      true -> {:noreply, tune(socket, socket.assigns.station)}
    end
  end

  def handle_event("play", _params, socket) do
    if socket.assigns.station && not live?(socket),
      do: {:noreply, tune(socket, socket.assigns.station)},
      else: {:noreply, socket}
  end

  def handle_event("stop", _params, socket) do
    if live?(socket), do: {:noreply, stop(socket)}, else: {:noreply, socket}
  end

  def handle_event("step", %{"dir" => dir}, socket) do
    shelf = Enum.map(Radio.list_stations(), &Broadcast.from_station/1)

    case shelf do
      [] ->
        {:noreply, socket}

      shelf ->
        index = Enum.find_index(shelf, &Broadcast.same?(&1, socket.assigns.station))
        count = length(shelf)

        next =
          case {index, dir} do
            {nil, "prev"} -> count - 1
            {nil, _} -> 0
            {i, "prev"} -> rem(i - 1 + count, count)
            {i, _} -> rem(i + 1, count)
          end

        {:noreply, tune(socket, Enum.at(shelf, next))}
    end
  end

  def handle_event("keep", _params, %{assigns: %{station: %Broadcast{} = b}} = socket) do
    case Radio.toggle_kept(b) do
      {:ok, _action, _station} ->
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, assign(socket, :error, "Couldn't keep this one on the shelf.")}
    end
  end

  def handle_event("keep", _params, socket), do: {:noreply, socket}

  ## The finder (⌘K)

  def handle_event("finder:open", _params, socket), do: {:noreply, open_finder(socket)}

  def handle_event("finder:toggle", _params, socket) do
    if socket.assigns.finder.open?,
      do: {:noreply, assign(socket, :finder, closed_finder())},
      else: {:noreply, open_finder(socket)}
  end

  def handle_event("finder:close", _params, socket) do
    {:noreply, assign(socket, :finder, closed_finder())}
  end

  def handle_event("finder:search", %{"q" => q}, socket) do
    term = Sanitize.text(q, 80)

    shelf =
      Radio.list_stations()
      |> Radio.filter_stations(term, nil)
      |> Enum.take(6)
      |> Enum.map(&Broadcast.from_station/1)

    finder = %{socket.assigns.finder | query: q, shelf: shelf}

    if term && String.length(term) >= 2 do
      {:noreply,
       socket
       |> assign(:finder, %{finder | searching?: true})
       |> start_async(:finder_search, fn -> Radio.search_directory(%{query: term}) end)}
    else
      {:noreply,
       socket
       |> cancel_async(:finder_search)
       |> assign(:finder, %{finder | remote: [], searching?: false})}
    end
  end

  def handle_event("finder:play", %{"key" => key}, socket) do
    %{shelf: shelf, remote: remote} = socket.assigns.finder

    case Enum.find(shelf ++ remote, &(Broadcast.key(&1) == key)) do
      nil -> {:noreply, socket}
      b -> {:noreply, socket |> assign(:finder, closed_finder()) |> tune(b)}
    end
  end

  def handle_event("finder:go", params, socket) do
    q = Sanitize.text(params["q"] || socket.assigns.finder.query, 80) || ""

    {:noreply,
     socket
     |> assign(:finder, closed_finder())
     |> push_navigate(to: discover_path(q))}
  end

  ## Async results

  @impl true
  def handle_async(:finder_search, {:ok, {:ok, stations}}, socket) do
    finder = %{socket.assigns.finder | remote: Enum.take(stations, 8), searching?: false}
    {:noreply, assign(socket, :finder, finder)}
  end

  def handle_async(:finder_search, _failed, socket) do
    {:noreply, assign(socket, :finder, %{socket.assigns.finder | remote: [], searching?: false})}
  end

  def handle_async({:icy, tune}, result, %{assigns: %{tune: tune, icy: tune}} = socket) do
    track =
      case result do
        {:ok, {:ok, title}} when is_binary(title) -> title
        _ -> socket.assigns.track
      end

    Process.send_after(self(), {:icy_tick, tune}, @icy_every)
    {:noreply, assign(socket, :track, track)}
  end

  def handle_async({:icy, _stale}, _result, socket), do: {:noreply, socket}

  ## Playback

  defp live?(socket), do: socket.assigns.status in [:tuning, :playing]

  defp tune(socket, %Broadcast{} = b) do
    b = with_shelf_id(b)
    Radio.record_play(b)
    tune = socket.assigns.tune + 1

    socket
    |> assign(station: b, status: :tuning, error: nil, track: nil, tune: tune, icy: nil)
    |> push_event("radio:play", %{tune: tune, station: Broadcast.to_client(b)})
    |> announce()
  end

  defp stop(socket) do
    tune = socket.assigns.tune + 1

    socket
    |> assign(status: :stopped, error: nil, track: nil, tune: tune, icy: nil)
    |> push_event("radio:stop", %{tune: tune})
    |> announce()
  end

  defp with_shelf_id(%Broadcast{} = b) do
    case Radio.find_station(b) do
      nil -> %{b | station_id: nil}
      station -> %{b | station_id: station.id}
    end
  end

  defp announce(socket) do
    Tuner.announce(socket.assigns.tab, %{
      station: socket.assigns.station,
      status: socket.assigns.status
    })

    socket
  end

  # ICY titles are polled only while a non-HLS stream is actually playing.
  # `@icy` holds the tune number of the active polling loop, if any.
  defp maybe_start_icy(
         %{assigns: %{status: :playing, icy: nil, station: %{hls?: false}}} = socket
       ) do
    if connected?(socket), do: start_icy(socket), else: socket
  end

  defp maybe_start_icy(socket), do: socket

  defp start_icy(socket) do
    %{tune: tune, station: %{stream_url: url}} = socket.assigns

    socket
    |> assign(:icy, tune)
    |> start_async({:icy, tune}, fn -> Icy.now_playing(url) end)
  end

  ## Finder helpers

  defp closed_finder, do: %{open?: false, query: "", shelf: [], remote: [], searching?: false}

  defp open_finder(socket) do
    shelf = Radio.list_stations() |> Enum.take(6) |> Enum.map(&Broadcast.from_station/1)
    assign(socket, :finder, %{closed_finder() | open?: true, shelf: shelf})
  end

  defp discover_path(""), do: ~p"/discover"
  defp discover_path(q), do: ~p"/discover?#{[q: q]}"

  ## Rendering

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :kept?, Radio.kept?(assigns.shelf, assigns.station))

    ~H"""
    <div id="wireless-root">
      <aside class="wireless" id="wireless-set" data-status={@status} aria-label="The wireless set">
        <div id="receiver" phx-hook="Receiver" phx-update="ignore" hidden>
          <audio id="receiver-audio" preload="none"></audio>
        </div>

        <div class="wireless__grain" aria-hidden="true"></div>

        <div class="wrap wireless__row">
          <div class="wireless__station">
            <span class="valve" data-status={@status} aria-hidden="true"></span>
            <div class="min-w-0">
              <p class="wireless__name" id="wireless-station">
                {if @station, do: @station.name, else: "Nothing tuned in yet"}
              </p>
              <p :if={@track} class="wireless__track" id="wireless-track" title={@track}>
                <.icon name="hero-musical-note-micro" class="size-3.5 shrink-0" />
                <span class="truncate">{@track}</span>
              </p>
              <p class="wireless__status" id="wireless-status" data-status={@status}>
                {status_line(@status, @station, @error)}
              </p>
            </div>
          </div>

          <.dial station={@station} status={@status} />

          <div class="wireless__controls">
            <button
              type="button"
              id="wireless-prev"
              class="icon-btn"
              phx-click="step"
              phx-value-dir="prev"
              title="Previous on the shelf"
              aria-label="Previous station on the shelf"
            >
              <.icon name="hero-backward-micro" class="size-4" />
            </button>

            <button
              type="button"
              id="wireless-toggle"
              class={["knob", @status in [:tuning, :playing] && "is-live"]}
              phx-click="toggle"
              disabled={is_nil(@station)}
              aria-label={knob_label(@status)}
              title={knob_label(@status)}
            >
              <%= case @status do %>
                <% :tuning -> %>
                  <.icon name="hero-arrow-path" class="size-5 motion-safe:animate-spin" />
                <% :playing -> %>
                  <.icon name="hero-pause-solid" class="size-5" />
                <% :error -> %>
                  <.icon name="hero-arrow-path" class="size-5" />
                <% _ -> %>
                  <.icon name="hero-play-solid" class="size-5 translate-x-px" />
              <% end %>
            </button>

            <button
              type="button"
              id="wireless-next"
              class="icon-btn"
              phx-click="step"
              phx-value-dir="next"
              title="Next on the shelf"
              aria-label="Next station on the shelf"
            >
              <.icon name="hero-forward-micro" class="size-4" />
            </button>

            <span class="wireless__sep" aria-hidden="true"></span>

            <button
              :if={@station}
              type="button"
              id="wireless-keep"
              class={["icon-btn keep", @kept? && "is-kept"]}
              phx-click="keep"
              aria-pressed={to_string(@kept?)}
              title={if @kept?, do: "On your shelf — click to let go", else: "Keep on your shelf"}
              aria-label={if @kept?, do: "Remove from shelf", else: "Keep on shelf"}
            >
              <.icon name={if @kept?, do: "hero-heart-solid", else: "hero-heart"} class="size-4" />
            </button>

            <a
              :if={@station && @station.homepage}
              href={@station.homepage}
              id="wireless-homepage"
              class="icon-btn"
              target="_blank"
              rel="noopener noreferrer"
              title="Visit the station"
              aria-label="Visit the station's website"
            >
              <.icon name="hero-arrow-up-right-micro" class="size-4" />
            </a>

            <div class="volume" id="wireless-volume" phx-update="ignore">
              <button
                type="button"
                id="volume-mute"
                class="icon-btn"
                aria-label="Mute"
                aria-pressed="false"
              >
                <.icon name="hero-speaker-wave-micro" class="size-4 volume__on" />
                <.icon name="hero-speaker-x-mark-micro" class="size-4 volume__off" />
              </button>
              <input
                type="range"
                id="volume-slider"
                class="volume__slider"
                min="0"
                max="1"
                step="0.01"
                value="0.8"
                aria-label="Volume"
              />
            </div>
          </div>
        </div>
      </aside>

      <.finder finder={@finder} />
    </div>
    """
  end

  attr :station, :any, required: true
  attr :status, :atom, required: true

  defp dial(assigns) do
    {low, high} = dial_range()

    marks =
      for khz <- [600, 800, 1000, 1200, 1400, 1600] do
        {khz, Float.round((khz - low) / (high - low) * 84 + 8, 2)}
      end

    assigns = assign(assigns, :marks, marks)

    ~H"""
    <div class="dial" aria-hidden="true">
      <div class="dial__glass">
        <span :for={{khz, pos} <- @marks} class="dial__mark" style={"left: #{pos}%"}>{khz}</span>
        <span class="dial__scale"></span>
        <span class="dial__needle" style={"left: #{dial_percent(@station)}%"}></span>
      </div>
      <span class="dial__band">
        AM · <span id="wireless-khz">{dial_khz(@station) || "—"}</span> kHz
      </span>
    </div>
    """
  end

  attr :finder, :map, required: true

  defp finder(assigns) do
    ~H"""
    <div
      :if={@finder.open?}
      id="finder"
      class="overlay"
      role="dialog"
      aria-modal="true"
      aria-label="Find a station"
      phx-window-keydown="finder:close"
      phx-key="Escape"
    >
      <div class="sheet sheet--finder" phx-click-away="finder:close">
        <.form
          for={%{}}
          as={:finder}
          id="finder-form"
          phx-change="finder:search"
          phx-submit="finder:go"
        >
          <label class="finder__field">
            <.icon name="hero-magnifying-glass" class="size-5 shrink-0" />
            <input
              type="text"
              id="finder-input"
              name="q"
              value={@finder.query}
              phx-debounce="250"
              phx-mounted={JS.focus()}
              placeholder="A station, a city, a mood…"
              autocomplete="off"
              class="finder__input"
            />
            <kbd class="kbd">Esc</kbd>
          </label>
        </.form>

        <div class="finder__results" id="finder-results">
          <section :if={@finder.shelf != []}>
            <h3 class="finder__group">From your shelf</h3>
            <.finder_item :for={b <- @finder.shelf} broadcast={b} />
          </section>

          <p :if={@finder.searching?} class="finder__hint" id="finder-searching">
            <.icon name="hero-arrow-path-micro" class="size-3.5 motion-safe:animate-spin" />
            Listening across the world dial…
          </p>

          <section :if={@finder.remote != []}>
            <h3 class="finder__group">On the world dial</h3>
            <.finder_item :for={b <- @finder.remote} broadcast={b} />
          </section>

          <p
            :if={@finder.shelf == [] and @finder.remote == [] and not @finder.searching?}
            class="finder__hint"
          >
            Nothing yet. Press <kbd class="kbd">↵</kbd> to search the whole world dial.
          </p>
        </div>

        <footer class="finder__foot">
          <span><kbd class="kbd">↵</kbd> search the world dial</span>
          <span>Click a station to tune in</span>
        </footer>
      </div>
    </div>
    """
  end

  attr :broadcast, Broadcast, required: true

  defp finder_item(assigns) do
    ~H"""
    <button
      type="button"
      class="finder__item"
      id={"finder-#{Broadcast.key(@broadcast)}"}
      phx-click="finder:play"
      phx-value-key={Broadcast.key(@broadcast)}
    >
      <.avatar name={@broadcast.name} favicon={@broadcast.favicon} class="avatar--sm" />
      <span class="min-w-0 flex-1">
        <span class="finder__name">{@broadcast.name}</span>
        <span class="finder__meta">{Broadcast.origin(@broadcast)} · {Broadcast.spec(@broadcast)}</span>
      </span>
      <.icon name="hero-play-micro" class="size-4 finder__play" />
    </button>
    """
  end

  defp knob_label(:playing), do: "Pause"
  defp knob_label(:tuning), do: "Stop tuning"
  defp knob_label(:error), do: "Try again"
  defp knob_label(_), do: "Play"

  defp status_line(:idle, nil, _), do: "Choose a station from your shelf or the world dial."
  defp status_line(:idle, _station, _), do: "Standing by — nothing plays until you ask."
  defp status_line(:tuning, _station, _), do: "Warming the valves, tuning in…"

  defp status_line(:playing, station, _),
    do: "On air · #{Broadcast.spec(station)} · #{Broadcast.origin(station)}"

  defp status_line(:stopped, _station, _), do: "Paused. The tea is still warm."
  defp status_line(:error, _station, nil), do: "Lost the signal."
  defp status_line(:error, _station, error), do: "Lost the signal · #{error}"
end
