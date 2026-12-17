defmodule HamWeb.Tuner do
  @moduledoc """
  Messaging between the pages of one browser tab and its wireless set
  (the sticky `HamWeb.PlayerLive`).

  Each page load generates a random tab id in `app.js` and sends it as a
  LiveView connect param, so every LiveView in that tab – the page *and*
  the sticky player – can find each other on the `"tab:<id>"` topic, while
  other tabs stay independent.

  Messages:

    * `{:tune, broadcast}` – page → player: play this (or stop, if it is
      already playing)
    * `:hello` – page → player: a page just mounted, tell it what's on air
    * `{:on_air, %{station: broadcast | nil, status: status}}` – player → pages
  """

  alias Ham.Radio.Broadcast

  @statuses [:idle, :tuning, :playing, :stopped, :error]

  @doc """
  Reads the tab id from the socket's connect params, falling back to the
  `"tab"` key of the LiveView session (how the page hands it to the sticky
  player). Returns `nil` until connected, or when the id is malformed.
  """
  def tab_id(socket, session \\ %{}) do
    if Phoenix.LiveView.connected?(socket) do
      params = Phoenix.LiveView.get_connect_params(socket) || %{}
      valid_tab(params["tab"]) || valid_tab(session["tab"])
    end
  end

  defp valid_tab(tab) when is_binary(tab) do
    if Regex.match?(~r/^[A-Za-z0-9_-]{8,64}$/, tab), do: tab
  end

  defp valid_tab(_), do: nil

  def subscribe(nil), do: :ok
  def subscribe(tab), do: Phoenix.PubSub.subscribe(Ham.PubSub, topic(tab))

  def tune(nil, _broadcast), do: :ok
  def tune(tab, %Broadcast{} = b), do: send_from(tab, {:tune, b})

  def hello(nil), do: :ok
  def hello(tab), do: send_from(tab, :hello)

  def announce(nil, _on_air), do: :ok

  def announce(tab, %{status: status} = on_air) when status in @statuses do
    send_from(tab, {:on_air, Map.take(on_air, [:station, :status])})
  end

  @doc "What pages assume before the player has said anything."
  def off_air, do: %{station: nil, status: :idle}

  @doc "True when `station` is the one on air and it is playing or tuning."
  def live?(%{station: on_air, status: status}, station) when status in [:tuning, :playing],
    do: Broadcast.same?(on_air, station)

  def live?(_on_air, _station), do: false

  @doc "True when `station` is the one on air and still tuning."
  def tuning?(%{station: on_air, status: :tuning}, station), do: Broadcast.same?(on_air, station)
  def tuning?(_on_air, _station), do: false

  defp topic(tab), do: "tab:" <> tab

  defp send_from(tab, message) do
    Phoenix.PubSub.broadcast_from(Ham.PubSub, self(), topic(tab), message)
  end
end
