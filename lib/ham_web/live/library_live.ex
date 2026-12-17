defmodule HamWeb.LibraryLive do
  @moduledoc """
  The Shelf: stations the listener keeps close.

  The full list lives in `@stations` (it is small and local); what is shown
  is a filtered view rendered through a stream. Any change to the shelf –
  from this page, the player, or another tab – arrives as `:shelf_changed`
  and simply reloads.
  """
  use HamWeb, :live_view

  import HamWeb.StationComponents

  alias Ham.Radio
  alias Ham.Radio.Broadcast
  alias Ham.Radio.Station
  alias HamWeb.Tuner

  @undo_ms 8_000
  @sorts [{"shelf", "Shelf order"}, {"recent", "Recently played"}, {"name", "A – Z"}]

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(query: "", tag: nil, sort: "shelf", undo: nil, form: nil, editing: nil)
      |> assign(:sorts, @sorts)
      |> load_shelf()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    assign(socket, page_title: "The Shelf", form: nil, editing: nil)
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(page_title: "Add a station", editing: nil)
    |> assign(:form, to_form(Radio.change_station(%Station{})))
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    with {int, ""} <- Integer.parse(id),
         %Station{} = station <- Radio.get_station(int) do
      socket
      |> assign(page_title: "Edit #{station.name}", editing: station)
      |> assign(:form, to_form(Radio.change_station(station)))
    else
      _ ->
        socket
        |> put_flash(:error, "That station is no longer on your shelf.")
        |> push_navigate(to: ~p"/")
    end
  end

  ## Filtering

  @impl true
  def handle_event("filter", %{"filter" => %{"q" => q}}, socket) do
    {:noreply, socket |> assign(:query, q) |> restream()}
  end

  def handle_event("tag", %{"tag" => tag}, socket) do
    tag = if tag == socket.assigns.tag or tag == "", do: nil, else: tag
    {:noreply, socket |> assign(:tag, tag) |> restream()}
  end

  def handle_event("sort", %{"sort" => sort}, socket) do
    sort = if sort in Radio.sorts(), do: sort, else: "shelf"
    {:noreply, socket |> assign(:sort, sort) |> load_shelf()}
  end

  def handle_event("clear_filters", _params, socket) do
    {:noreply, socket |> assign(query: "", tag: nil) |> restream()}
  end

  ## Station actions

  def handle_event("tune", %{"id" => id}, socket) do
    with_station(socket, id, fn station ->
      if socket.assigns.tab do
        Tuner.tune(socket.assigns.tab, Broadcast.from_station(station))
        socket
      else
        put_flash(socket, :error, "Still warming up — try again in a moment.")
      end
    end)
  end

  def handle_event("pin", %{"id" => id}, socket) do
    with_station(socket, id, fn station ->
      case Radio.toggle_pin(station) do
        {:ok, _} -> socket
        {:error, _} -> put_flash(socket, :error, "Couldn't move that station.")
      end
    end)
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with_station(socket, id, fn station ->
      case Radio.delete_station(station) do
        {:ok, deleted} ->
          ref = make_ref()
          Process.send_after(self(), {:forget_undo, ref}, @undo_ms)
          assign(socket, :undo, %{station: deleted, ref: ref})

        {:error, _} ->
          put_flash(socket, :error, "Couldn't take that station off the shelf.")
      end
    end)
  end

  def handle_event("undo", _params, %{assigns: %{undo: %{station: station}}} = socket) do
    case Radio.restore_station(station) do
      {:ok, _} ->
        {:noreply, assign(socket, :undo, nil)}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(:undo, nil)
         |> put_flash(:error, "That station is already back on your shelf.")}
    end
  end

  def handle_event("undo", _params, socket), do: {:noreply, socket}

  def handle_event("dismiss_undo", _params, socket), do: {:noreply, assign(socket, :undo, nil)}

  ## Add / edit sheet

  def handle_event("validate", %{"station" => params}, socket) do
    changeset =
      (socket.assigns.editing || %Station{})
      |> Radio.change_station(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("save", %{"station" => params}, socket) do
    result =
      case socket.assigns.editing do
        nil -> Radio.create_station(params)
        station -> Radio.update_station(station, params)
      end

    case result do
      {:ok, station} ->
        verb = if socket.assigns.editing, do: "Updated", else: "Kept"

        {:noreply,
         socket
         |> put_flash(:info, "#{verb} “#{station.name}” on your shelf.")
         |> push_patch(to: ~p"/")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  def handle_event("close_sheet", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/")}
  end

  ## Messages

  @impl true
  def handle_info(:shelf_changed, socket), do: {:noreply, load_shelf(socket)}

  def handle_info({:on_air, on_air}, socket) do
    # Re-render only the rows whose on-air state may have changed.
    touched = [socket.assigns.previous_on_air.station, on_air.station]

    socket =
      socket
      |> visible()
      |> Enum.filter(fn s ->
        b = Broadcast.from_station(s)
        Enum.any?(touched, &Broadcast.same?(&1, b))
      end)
      |> Enum.reduce(socket, &stream_insert(&2, :stations, &1))

    {:noreply, socket}
  end

  def handle_info({:forget_undo, ref}, %{assigns: %{undo: %{ref: ref}}} = socket) do
    {:noreply, assign(socket, :undo, nil)}
  end

  def handle_info({:forget_undo, _ref}, socket), do: {:noreply, socket}

  ## Helpers

  defp load_shelf(socket) do
    stations = Radio.list_stations(sort: socket.assigns.sort)

    socket
    |> assign(:stations, stations)
    |> assign(:count, length(stations))
    |> assign(:pinned_count, Enum.count(stations, & &1.pinned))
    |> assign(:tags, Radio.top_tags(stations))
    |> restream()
  end

  defp restream(socket) do
    visible = visible(socket)

    socket
    |> assign(:visible_count, length(visible))
    |> stream(:stations, visible, reset: true)
  end

  defp visible(socket) do
    Radio.filter_stations(socket.assigns.stations, socket.assigns.query, socket.assigns.tag)
  end

  defp with_station(socket, id, fun) do
    with {int, ""} <- Integer.parse(to_string(id)),
         %Station{} = station <- Enum.find(socket.assigns.stations, &(&1.id == int)) do
      {:noreply, fun.(station)}
    else
      _ -> {:noreply, socket}
    end
  end

  defp filtering?(assigns), do: assigns.query != "" or not is_nil(assigns.tag)

  defp tag_id(tag), do: "shelf-tag-" <> String.replace(tag, ~r/[^a-z0-9]+/, "-")

  defp on_air_label(%{status: :playing}), do: "On air"
  defp on_air_label(%{status: :tuning}), do: "Tuning"
  defp on_air_label(_), do: "Standby"

  ## Rendering

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} socket={@socket} tab={@tab} section={:shelf} shelf_count={@count}>
      <.page_head id="shelf-head" eyebrow="Vol. I · Your collection" title="The Shelf">
        <:lede>
          Stations you keep close, like well-thumbed records. Nothing plays until you ask —
          pour a cup, then turn the dial.
        </:lede>
        <:stat label="Kept" id="stat-kept">{@count}</:stat>
        <:stat label="Pinned" id="stat-pinned">{@pinned_count}</:stat>
        <:stat label="The set" id="stat-set">{on_air_label(@on_air)}</:stat>
      </.page_head>

      <section :if={@count > 0} class="toolbar" id="shelf-toolbar">
        <div class="toolbar__row">
          <.form
            for={to_form(%{"q" => @query}, as: :filter)}
            id="shelf-filter"
            phx-change="filter"
            phx-submit="filter"
            class="toolbar__search"
          >
            <.icon name="hero-magnifying-glass-micro" class="toolbar__search-icon size-4" />
            <.input
              name="filter[q]"
              id="shelf-filter-q"
              type="search"
              value={@query}
              placeholder="Filter by name, country, tag or note…"
              phx-debounce="150"
              autocomplete="off"
            />
          </.form>

          <div class="segmented" role="group" aria-label="Order">
            <button
              :for={{value, label} <- @sorts}
              type="button"
              id={"shelf-sort-#{value}"}
              class={["segmented__item", @sort == value && "is-current"]}
              phx-click="sort"
              phx-value-sort={value}
              aria-pressed={to_string(@sort == value)}
            >
              {label}
            </button>
          </div>
        </div>

        <div :if={@tags != []} class="chips" id="shelf-tags" role="group" aria-label="Tags">
          <button
            type="button"
            id="shelf-tag-all"
            class={["chip", is_nil(@tag) && "is-current"]}
            phx-click="tag"
            phx-value-tag=""
          >
            Everything
          </button>
          <button
            :for={{tag, n} <- @tags}
            type="button"
            id={tag_id(tag)}
            class={["chip", @tag == tag && "is-current"]}
            phx-click="tag"
            phx-value-tag={tag}
          >
            {tag} <span class="chip__count">{n}</span>
          </button>
        </div>
      </section>

      <section id="shelf" class="catalogue">
        <div :if={@visible_count > 0} class="catalogue__head" aria-hidden="true">
          <span></span><span>Dial</span><span>Station</span><span>Tags</span><span>Signal</span>
          <span></span>
        </div>

        <div id="shelf-stations" phx-update="stream" class="catalogue__list">
          <div id="shelf-empty" class="hidden only:block">
            <%= if filtering?(assigns) do %>
              <.quiet_state id="shelf-no-matches" title="Nothing on the shelf by that name">
                Try a gentler filter, or clear it to see everything you keep.
                <:actions>
                  <.button id="shelf-clear-filters" phx-click="clear_filters">Clear filters</.button>
                </:actions>
              </.quiet_state>
            <% else %>
              <.quiet_state id="shelf-empty-state" title="The shelf is bare, the kettle is on">
                Wander the world dial for a teahouse in Hangzhou, a jazz cellar in Paris,
                or a quiet classical hour — keep the ones you love. Or add a stream by its address.
                <:actions>
                  <.button navigate={~p"/discover"} variant="primary" id="empty-go-dial">
                    <.icon name="hero-globe-asia-australia-micro" class="size-4" />
                    Explore the world dial
                  </.button>
                  <.button patch={~p"/stations/new"} id="empty-add-station">
                    <.icon name="hero-plus-micro" class="size-4" /> Add by address
                  </.button>
                </:actions>
              </.quiet_state>
            <% end %>
          </div>

          <.station_row
            :for={{dom_id, station} <- @streams.stations}
            id={dom_id}
            broadcast={Broadcast.from_station(station)}
            live?={Tuner.live?(@on_air, Broadcast.from_station(station))}
            tuning?={Tuner.tuning?(@on_air, Broadcast.from_station(station))}
            pinned?={station.pinned}
            note={station.note}
            tune={JS.push("tune", value: %{id: station.id})}
            tune_id={"tune-#{station.id}"}
          >
            <:actions>
              <button
                type="button"
                id={"pin-#{station.id}"}
                class={["icon-btn", station.pinned && "is-active"]}
                phx-click="pin"
                phx-value-id={station.id}
                title={if station.pinned, do: "Unpin", else: "Pin to the top"}
                aria-label={
                  if station.pinned, do: "Unpin #{station.name}", else: "Pin #{station.name}"
                }
              >
                <.icon
                  name={if station.pinned, do: "hero-bookmark-solid", else: "hero-bookmark"}
                  class="size-4"
                />
              </button>
              <.link
                patch={~p"/stations/#{station}/edit"}
                id={"edit-#{station.id}"}
                class="icon-btn"
                title="Edit"
                aria-label={"Edit #{station.name}"}
              >
                <.icon name="hero-pencil" class="size-4" />
              </.link>
              <button
                type="button"
                id={"delete-#{station.id}"}
                class="icon-btn icon-btn--danger"
                phx-click="delete"
                phx-value-id={station.id}
                title="Take off the shelf"
                aria-label={"Remove #{station.name}"}
              >
                <.icon name="hero-trash" class="size-4" />
              </button>
            </:actions>
          </.station_row>
        </div>
      </section>

      <div :if={@undo} id="undo-toast" class="undo" role="status" aria-live="polite">
        <span class="truncate">Took “{@undo.station.name}” off the shelf.</span>
        <button type="button" id="undo-delete" class="undo__btn" phx-click="undo">Undo</button>
        <button
          type="button"
          class="undo__close"
          phx-click="dismiss_undo"
          aria-label="Dismiss"
        >
          <.icon name="hero-x-mark-micro" class="size-4" />
        </button>
      </div>

      <.station_sheet :if={@form} form={@form} editing={@editing} />
    </Layouts.app>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :editing, Station, default: nil

  defp station_sheet(assigns) do
    ~H"""
    <div
      id="station-sheet"
      class="overlay"
      role="dialog"
      aria-modal="true"
      aria-labelledby="station-sheet-title"
      phx-window-keydown="close_sheet"
      phx-key="Escape"
    >
      <div class="sheet" phx-click-away="close_sheet">
        <header class="sheet__head">
          <div>
            <p class="eyebrow">{if @editing, do: "Amend the label", else: "A new record"}</p>
            <h2 id="station-sheet-title" class="sheet__title">
              {if @editing, do: @editing.name, else: "Add a station"}
            </h2>
          </div>
          <button
            type="button"
            id="station-sheet-close"
            class="icon-btn"
            phx-click="close_sheet"
            aria-label="Close"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </header>

        <.form
          for={@form}
          id="station-form"
          phx-change="validate"
          phx-submit="save"
          class="sheet__body"
        >
          <.input
            field={@form[:name]}
            label="Name"
            placeholder="Evening Teahouse"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:stream_url]}
            type="url"
            label="Stream address"
            placeholder="https://…/stream.mp3"
            hint="MP3, AAC, OGG or an HLS .m3u8 playlist."
            class="control--mono"
            required
          />
          <.input
            field={@form[:homepage]}
            type="url"
            label="Website"
            placeholder="https://… (optional)"
          />
          <div class="sheet__pair">
            <.input field={@form[:country]} label="Country" placeholder="China" />
            <.input
              field={@form[:country_code]}
              label="Code"
              placeholder="CN"
              maxlength="2"
              class="control--mono uppercase"
            />
          </div>
          <.input
            field={@form[:tags]}
            label="Tags"
            placeholder="guzheng, tea, evening"
            hint="Separate with commas."
          />
          <.input
            field={@form[:note]}
            type="textarea"
            label="A note to yourself"
            placeholder="For slow Sunday mornings…"
            rows="3"
          />
          <.input field={@form[:pinned]} type="checkbox" label="Pin to the top of the shelf" />

          <footer class="sheet__foot">
            <.button type="button" variant="ghost" phx-click="close_sheet">Cancel</.button>
            <.button
              type="submit"
              variant="primary"
              id="station-form-save"
              phx-disable-with="Saving…"
            >
              {if @editing, do: "Save changes", else: "Keep on my shelf"}
            </.button>
          </footer>
        </.form>
      </div>
    </div>
    """
  end
end
