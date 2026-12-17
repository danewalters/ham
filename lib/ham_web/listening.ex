defmodule HamWeb.Listening do
  @moduledoc """
  `on_mount` hook for every routed page: joins the tab's channel to the
  wireless set, subscribes to shelf changes, asks the player what is on air,
  and keeps `@on_air` current.

  Pages that need to react further (e.g. re-render the rows whose playing
  state changed) also receive `{:on_air, ...}` in their own `handle_info/2`.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias HamWeb.Tuner

  def on_mount(:default, _params, _session, socket) do
    tab = Tuner.tab_id(socket)

    if connected?(socket) do
      Ham.Radio.subscribe()
      Tuner.subscribe(tab)
      Tuner.hello(tab)
    end

    socket =
      socket
      |> assign(:tab, tab)
      |> assign(:on_air, Tuner.off_air())
      |> assign(:previous_on_air, Tuner.off_air())
      |> attach_hook(:on_air, :handle_info, &track_on_air/2)

    {:cont, socket}
  end

  # Store the new state, remembering the previous one so the page can
  # re-render exactly the rows that changed.
  defp track_on_air({:on_air, on_air}, socket) do
    socket = assign(socket, :previous_on_air, socket.assigns.on_air)
    {:cont, assign(socket, :on_air, on_air)}
  end

  # Pages ignore messages meant for the player.
  defp track_on_air({:tune, _}, socket), do: {:halt, socket}
  defp track_on_air(:hello, socket), do: {:halt, socket}
  defp track_on_air(_message, socket), do: {:cont, socket}
end
