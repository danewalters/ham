defmodule HamWeb.StationComponents do
  @moduledoc """
  Presentation pieces shared by the shelf, the world dial and the wireless set.
  """
  use HamWeb, :html

  alias Ham.Radio.Broadcast

  @dial_low 530
  @dial_high 1700

  @doc """
  A pretend AM frequency for a station, stable across visits. Used for the
  catalogue number on each row and the needle on the wireless set's dial.
  """
  def dial_khz(nil), do: nil

  def dial_khz(%Broadcast{} = b) do
    steps = div(@dial_high - @dial_low, 10) + 1
    @dial_low + rem(:erlang.phash2(b.stream_url), steps) * 10
  end

  @doc "Needle position on the dial, 0–100."
  def dial_percent(nil), do: 8

  def dial_percent(%Broadcast{} = b) do
    Float.round((dial_khz(b) - @dial_low) / (@dial_high - @dial_low) * 84 + 8, 2)
  end

  def dial_range, do: {@dial_low, @dial_high}

  @doc "Up to two letters for the fallback avatar."
  def monogram(name) do
    name
    # Bracketed asides like "(HLS)" or "（粤语）" aren't part of the name.
    |> String.replace(~r/[(\[（【].*?[)\]）】]/u, " ")
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> case do
      [] -> "FM"
      # One word (every CJK name is one): its first two characters.
      [word] -> word |> String.slice(0, 2) |> String.upcase()
      [a, b | _] -> String.upcase(String.first(a) <> String.first(b))
    end
  end

  ## Page head

  attr :id, :string, required: true
  attr :eyebrow, :string, required: true
  attr :title, :string, required: true
  slot :lede, required: true

  slot :stat do
    attr :label, :string, required: true
    attr :id, :string
  end

  def page_head(assigns) do
    ~H"""
    <section class="page-head" id={@id}>
      <div class="page-head__text">
        <p class="eyebrow">{@eyebrow}</p>
        <h1 class="page-head__title">{@title}</h1>
        <p class="page-head__lede">{render_slot(@lede)}</p>
      </div>
      <dl :if={@stat != []} class="ledger">
        <div :for={stat <- @stat} class="ledger__cell">
          <dt>{stat.label}</dt>
          <dd id={stat[:id]}>{render_slot(stat)}</dd>
        </div>
      </dl>
    </section>
    """
  end

  ## Station row

  attr :id, :string, required: true
  attr :broadcast, Broadcast, required: true
  attr :live?, :boolean, default: false
  attr :tuning?, :boolean, default: false
  attr :pinned?, :boolean, default: false
  attr :note, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :tune, :any, required: true, doc: "phx-click for the tune button"
  attr :tune_id, :string, required: true
  slot :actions

  def station_row(assigns) do
    ~H"""
    <article id={@id} class={["station", @live? && "is-live", @pinned? && "is-pinned"]}>
      <.tune_button
        id={@tune_id}
        name={@broadcast.name}
        live?={@live?}
        tuning?={@tuning?}
        phx-click={@tune}
      />

      <span class="station__khz" aria-hidden="true">
        {dial_khz(@broadcast)}<small>kHz</small>
      </span>

      <div class="station__main">
        <.avatar name={@broadcast.name} favicon={@broadcast.favicon} />
        <div class="min-w-0">
          <h3 class="station__name">
            <span class="truncate">{@broadcast.name}</span>
            <span :if={@pinned?} class="station__pin" title="Pinned">
              <.icon name="hero-bookmark-solid" class="size-3" />
            </span>
            <span :if={@live?} class="station__onair">On air</span>
          </h3>
          <p class={["station__sub", @note && "station__sub--note"]}>
            {@note || @subtitle || Broadcast.origin(@broadcast)}
          </p>
        </div>
      </div>

      <ul class="station__tags" aria-label="Tags">
        <li :for={tag <- Enum.take(@broadcast.tags, 3)} class="tag">{tag}</li>
      </ul>

      <span class="station__spec">{Broadcast.spec(@broadcast)}</span>

      <div class="station__actions">{render_slot(@actions)}</div>
    </article>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :live?, :boolean, default: false
  attr :tuning?, :boolean, default: false
  attr :rest, :global

  def tune_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      class={["tune", @live? && "is-live"]}
      aria-label={if @live?, do: "Stop #{@name}", else: "Play #{@name}"}
      aria-pressed={to_string(@live?)}
      {@rest}
    >
      <%= cond do %>
        <% @tuning? -> %>
          <.icon name="hero-arrow-path-micro" class="size-4 motion-safe:animate-spin" />
        <% @live? -> %>
          <span class="eq" aria-hidden="true"><i></i><i></i><i></i></span>
        <% true -> %>
          <.icon name="hero-play-solid" class="size-4 translate-x-px" />
      <% end %>
    </button>
    """
  end

  attr :name, :string, required: true
  attr :favicon, :string, default: nil
  attr :class, :any, default: nil

  def avatar(assigns) do
    ~H"""
    <span class={["avatar", @class]} aria-hidden="true">
      <span class="avatar__letters">{monogram(@name)}</span>
      <img
        :if={@favicon}
        src={@favicon}
        alt=""
        loading="lazy"
        decoding="async"
        referrerpolicy="no-referrer"
        phx-mounted={JS.ignore_attributes(["data-loaded"])}
      />
    </span>
    """
  end

  ## Empty / quiet states

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true
  slot :actions

  def quiet_state(assigns) do
    ~H"""
    <div id={@id} class={["quiet", @class]}>
      <svg class="quiet__cup" viewBox="0 0 64 64" aria-hidden="true">
        <path d="M24 10c-3 4 3 6 0 10M32 8c-3 4 3 6 0 10M40 10c-3 4 3 6 0 10" />
        <path d="M12 28h36v8a16 16 0 0 1-16 16h-4a16 16 0 0 1-16-16z" />
        <path d="M48 31h3a6 6 0 0 1 0 12h-4" />
        <path d="M8 56h48" />
      </svg>
      <h2 class="quiet__title">{@title}</h2>
      <p class="quiet__body">{render_slot(@inner_block)}</p>
      <div :if={@actions != []} class="quiet__actions">{render_slot(@actions)}</div>
    </div>
    """
  end
end
