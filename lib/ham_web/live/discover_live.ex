defmodule HamWeb.DiscoverLive do
  @moduledoc """
  The World Dial: browse the open Radio Browser directory.

  Filters live in the URL (`?q=&country=&tag=&order=`), so every view is
  linkable and the back button works. Results are fetched asynchronously;
  because a later `start_async/3` with the same name wins, a slow, stale
  search can never overwrite a newer one.
  """
  use HamWeb, :live_view

  import HamWeb.StationComponents

  alias Ham.Radio
  alias Ham.Radio.Broadcast
  alias Ham.Radio.Directory
  alias Ham.Radio.Sanitize
  alias HamWeb.Tuner

  @moods [
    {"chinese", "Chinese"},
    {"traditional", "Traditional"},
    {"classical", "Classical"},
    {"jazz", "Jazz"},
    {"lounge", "Lounge"},
    {"ambient", "Ambient"},
    {"lofi", "Lo-fi"},
    {"folk", "Folk"},
    {"oldies", "Oldies"},
    {"news", "News & talk"}
  ]

  @places [
    {"CN", "China"},
    {"TW", "Taiwan"},
    {"HK", "Hong Kong"},
    {"JP", "Japan"},
    {"KR", "Korea"},
    {"FR", "France"},
    {"GB", "Britain"},
    {"US", "America"}
  ]

  @default_filters %{query: "", country: "", tag: "", order: "votes"}

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(page_title: "The World Dial", moods: @moods, places: @places)
      |> assign(orders: Directory.orders(), countries: [], shelf: Radio.shelf_index())
      |> assign(filters: nil, by_key: %{}, keys: [], offset: 0)
      |> assign(loading: nil, error: nil, more?: false)
      |> stream_configure(:results, dom_id: &("dial-" <> Broadcast.key(&1)))
      |> stream(:results, [])

    socket =
      if connected?(socket),
        do: start_async(socket, :countries, fn -> Radio.list_countries() end),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = %{
      query: Sanitize.text(params["q"], 80) || "",
      country: Sanitize.code(params["country"], 2) || "",
      tag: (Sanitize.text(params["tag"], 40) || "") |> String.downcase(),
      order: Directory.normalize_order(params["order"])
    }

    if filters == socket.assigns.filters do
      {:noreply, socket}
    else
      {:noreply, socket |> assign(:filters, filters) |> search(0)}
    end
  end

  ## Filters (all of them just patch the URL)

  @impl true
  def handle_event("search", %{"dial" => %{"q" => q}}, socket) do
    {:noreply, patch(socket, query: q)}
  end

  def handle_event("country", %{"dial" => %{"country" => code}}, socket) do
    {:noreply, patch(socket, country: code)}
  end

  def handle_event("country", %{"code" => code}, socket) do
    code = if code == socket.assigns.filters.country, do: "", else: code
    {:noreply, patch(socket, country: code)}
  end

  def handle_event("tag", %{"tag" => tag}, socket) do
    tag = if tag == socket.assigns.filters.tag, do: "", else: tag
    {:noreply, patch(socket, tag: tag)}
  end

  def handle_event("order", %{"order" => order}, socket) do
    {:noreply, patch(socket, order: order)}
  end

  def handle_event("reset", _params, socket),
    do: {:noreply, push_patch(socket, to: ~p"/discover")}

  # The error state replaces the list, so a retry always starts from the top.
  def handle_event("retry", _params, socket), do: {:noreply, search(socket, 0)}

  def handle_event("more", _params, socket) do
    if socket.assigns.more? and is_nil(socket.assigns.loading) do
      {:noreply, search(socket, socket.assigns.offset + Directory.page_size())}
    else
      {:noreply, socket}
    end
  end

  ## Station actions

  def handle_event("tune", %{"key" => key}, socket) do
    case Map.fetch(socket.assigns.by_key, key) do
      {:ok, b} when is_binary(socket.assigns.tab) ->
        Tuner.tune(socket.assigns.tab, b)
        {:noreply, socket}

      {:ok, _b} ->
        {:noreply, put_flash(socket, :error, "Still warming up — try again in a moment.")}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("keep", %{"key" => key}, socket) do
    with {:ok, b} <- Map.fetch(socket.assigns.by_key, key),
         {:ok, _action, _station} <- Radio.toggle_kept(b) do
      # Show the new heart in this very diff; the :shelf_changed broadcast
      # that follows refreshes the rest.
      {:noreply,
       socket
       |> assign(:shelf, Radio.shelf_index())
       |> stream_insert(:results, b)}
    else
      {:error, _} -> {:noreply, put_flash(socket, :error, "Couldn't keep that station.")}
      :error -> {:noreply, socket}
    end
  end

  ## Async results

  @impl true
  def handle_async(:search, {:ok, {:ok, stations}}, socket) do
    fresh? = socket.assigns.loading == :fresh

    new =
      if fresh?,
        do: stations,
        else: Enum.reject(stations, &Map.has_key?(socket.assigns.by_key, Broadcast.key(&1)))

    by_key = Map.new(new, &{Broadcast.key(&1), &1})

    socket =
      socket
      |> assign(
        loading: nil,
        error: nil,
        more?: length(stations) == Directory.page_size(),
        by_key: if(fresh?, do: by_key, else: Map.merge(socket.assigns.by_key, by_key)),
        keys:
          if(fresh?,
            do: Enum.map(new, &Broadcast.key/1),
            else: socket.assigns.keys ++ Enum.map(new, &Broadcast.key/1)
          )
      )
      |> stream(:results, new, reset: fresh?)

    {:noreply, socket}
  end

  def handle_async(:search, _failed, socket) do
    {:noreply,
     assign(socket,
       loading: nil,
       error: "The airwaves are quiet just now — Radio Browser didn't answer."
     )}
  end

  def handle_async(:countries, {:ok, {:ok, countries}}, socket) do
    {:noreply, assign(socket, :countries, countries)}
  end

  def handle_async(:countries, _failed, socket), do: {:noreply, socket}

  ## Messages

  @impl true
  def handle_info(:shelf_changed, socket) do
    # Hearts may have changed anywhere; re-render the rows in place.
    {:noreply,
     socket
     |> assign(:shelf, Radio.shelf_index())
     |> stream(:results, results(socket))}
  end

  def handle_info({:on_air, on_air}, socket) do
    touched = [socket.assigns.previous_on_air.station, on_air.station]

    socket =
      socket
      |> results()
      |> Enum.filter(fn b -> Enum.any?(touched, &Broadcast.same?(&1, b)) end)
      |> Enum.reduce(socket, &stream_insert(&2, :results, &1))

    {:noreply, socket}
  end

  ## Helpers

  defp search(socket, offset) do
    filters = Map.put(socket.assigns.filters, :offset, offset)
    loading = if offset == 0, do: :fresh, else: :more

    socket = assign(socket, loading: loading, error: nil, offset: offset)

    socket =
      if loading == :fresh,
        do:
          socket
          |> assign(by_key: %{}, keys: [], more?: false)
          |> stream(:results, [], reset: true),
        else: socket

    start_async(socket, :search, fn -> Radio.search_directory(filters) end)
  end

  defp results(socket), do: Enum.map(socket.assigns.keys, &Map.fetch!(socket.assigns.by_key, &1))

  defp patch(socket, changes) do
    f = Map.merge(socket.assigns.filters, Map.new(changes))

    params =
      [q: f.query, country: f.country, tag: f.tag, order: f.order]
      |> Enum.reject(fn {k, v} -> v in [nil, ""] or v == Map.get(@default_filters, key(k)) end)

    push_patch(socket, to: ~p"/discover?#{params}")
  end

  defp key(:q), do: :query
  defp key(k), do: k

  defp filtered?(filters), do: Map.delete(filters, :offset) != @default_filters

  defp band_label(%{country: ""}, _countries), do: "Everywhere"

  defp band_label(%{country: code}, countries) do
    case Enum.find(countries, &(&1.code == code)) do
      %{name: name} -> name
      nil -> code
    end
  end

  defp slug(value), do: value |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-")

  ## Rendering

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} socket={@socket} tab={@tab} section={:dial}>
      <.page_head id="dial-head" eyebrow="Vol. II · Out across the air" title="The World Dial">
        <:lede>
          Some forty thousand open stations, gathered by the Radio Browser community.
          Wander by place, by mood, or by the hour — and keep what moves you.
        </:lede>
        <:stat label="Listed" id="stat-listed">{length(@keys)}</:stat>
        <:stat label="Band" id="stat-band">{band_label(@filters, @countries)}</:stat>
      </.page_head>

      <section class="toolbar" id="dial-toolbar">
        <div class="toolbar__row">
          <.form
            for={to_form(%{"q" => @filters.query}, as: :dial)}
            id="dial-search"
            phx-change="search"
            phx-submit="search"
            class="toolbar__search"
          >
            <.icon name="hero-magnifying-glass-micro" class="toolbar__search-icon size-4" />
            <.input
              name="dial[q]"
              id="dial-search-q"
              type="search"
              value={@filters.query}
              placeholder="Search station names — Hangzhou, FIP, Classic FM…"
              phx-debounce="350"
              autocomplete="off"
            />
          </.form>

          <.form for={to_form(%{}, as: :dial)} id="dial-country" phx-change="country">
            <.input
              type="select"
              name="dial[country]"
              id="dial-country-select"
              value={@filters.country}
              prompt="All countries"
              options={Enum.map(@countries, &{"#{&1.name} · #{&1.count}", &1.code})}
              aria-label="Country"
            />
          </.form>

          <div class="segmented" role="group" aria-label="Order">
            <button
              :for={{value, label} <- @orders}
              type="button"
              id={"dial-order-#{value}"}
              class={["segmented__item", @filters.order == value && "is-current"]}
              phx-click="order"
              phx-value-order={value}
              aria-pressed={to_string(@filters.order == value)}
            >
              {label}
            </button>
          </div>
        </div>

        <div class="chips" id="dial-places" role="group" aria-label="Places">
          <span class="chips__label">Places</span>
          <button
            :for={{code, label} <- @places}
            type="button"
            id={"dial-place-#{slug(code)}"}
            class={["chip", @filters.country == code && "is-current"]}
            phx-click="country"
            phx-value-code={code}
          >
            {label}
          </button>
        </div>

        <div class="chips" id="dial-moods" role="group" aria-label="Moods">
          <span class="chips__label">Moods</span>
          <button
            :for={{tag, label} <- @moods}
            type="button"
            id={"dial-mood-#{slug(tag)}"}
            class={["chip", @filters.tag == tag && "is-current"]}
            phx-click="tag"
            phx-value-tag={tag}
          >
            {label}
          </button>
          <button
            :if={filtered?(@filters)}
            type="button"
            id="dial-reset"
            class="chip chip--reset"
            phx-click="reset"
          >
            <.icon name="hero-x-mark-micro" class="size-3.5" /> Clear all
          </button>
        </div>
      </section>

      <.quiet_state :if={@error} id="dial-error" title="Static on the line">
        {@error} Check your connection and try once more.
        <:actions>
          <.button variant="primary" id="dial-retry" phx-click="retry">
            <.icon name="hero-arrow-path-micro" class="size-4" /> Try again
          </.button>
        </:actions>
      </.quiet_state>

      <div :if={@loading == :fresh} id="dial-loading" class="catalogue" aria-busy="true">
        <div :for={i <- 1..7} class="station station--ghost" style={"--i: #{i}"}>
          <span class="ghost ghost--round"></span>
          <span class="ghost ghost--khz"></span>
          <span class="ghost ghost--name"></span>
          <span class="ghost ghost--tags"></span>
          <span class="ghost ghost--spec"></span>
        </div>
      </div>

      <%!-- The stream container is always in the DOM: items streamed while it
           is absent would be lost. Loading and error states sit alongside it. --%>
      <section id="dial" class="catalogue">
        <div :if={@keys != []} class="catalogue__head" aria-hidden="true">
          <span></span><span>Dial</span><span>Station</span><span>Tags</span><span>Signal</span>
          <span></span>
        </div>

        <div id="dial-results" phx-update="stream" class="catalogue__list">
          <div id="dial-empty" class="hidden only:block">
            <.quiet_state
              :if={is_nil(@loading) and is_nil(@error)}
              id="dial-empty-state"
              title="Only static on this frequency"
            >
              No stations matched. Loosen a filter, or try another word.
              <:actions>
                <.button phx-click="reset">Back to the most loved</.button>
              </:actions>
            </.quiet_state>
          </div>

          <.station_row
            :for={{dom_id, b} <- @streams.results}
            id={dom_id}
            broadcast={b}
            live?={Tuner.live?(@on_air, b)}
            tuning?={Tuner.tuning?(@on_air, b)}
            subtitle={Enum.join(Enum.reject([Broadcast.origin(b), b.language], &is_nil/1), " · ")}
            tune={JS.push("tune", value: %{key: Broadcast.key(b)})}
            tune_id={"tune-#{Broadcast.key(b)}"}
          >
            <:actions>
              <button
                type="button"
                id={"keep-#{Broadcast.key(b)}"}
                class={["keep-btn", Radio.kept?(@shelf, b) && "is-kept"]}
                phx-click="keep"
                phx-value-key={Broadcast.key(b)}
                aria-pressed={to_string(Radio.kept?(@shelf, b))}
              >
                <.icon
                  name={if Radio.kept?(@shelf, b), do: "hero-heart-solid", else: "hero-heart"}
                  class="size-4"
                />
                <span>{if Radio.kept?(@shelf, b), do: "Kept", else: "Keep"}</span>
              </button>
            </:actions>
          </.station_row>
        </div>

        <div :if={@more?} class="catalogue__more">
          <.button id="dial-more" phx-click="more" disabled={@loading == :more}>
            <%= if @loading == :more do %>
              <.icon name="hero-arrow-path-micro" class="size-4 motion-safe:animate-spin" />
              Turning the dial…
            <% else %>
              Further along the dial <.icon name="hero-arrow-down-micro" class="size-4" />
            <% end %>
          </.button>
        </div>
      </section>
    </Layouts.app>
    """
  end
end
