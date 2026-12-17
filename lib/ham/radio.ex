defmodule Ham.Radio do
  @moduledoc """
  The listener's shelf of kept stations, plus thin delegation to the
  Radio Browser directory.

  Every successful change to the shelf is announced on the `"shelf"` PubSub
  topic as `:shelf_changed`. Listeners simply reload; SQLite stays the one
  source of truth, and open tabs stay in step with each other.
  """

  import Ecto.Query, warn: false

  alias Ham.Radio.Broadcast
  alias Ham.Radio.Directory
  alias Ham.Radio.Sanitize
  alias Ham.Radio.Station
  alias Ham.Repo

  @topic "shelf"

  ## Change notifications

  @doc "Subscribes the caller to `:shelf_changed` messages."
  def subscribe, do: Phoenix.PubSub.subscribe(Ham.PubSub, @topic)

  defp notify({:ok, _} = result) do
    Phoenix.PubSub.broadcast(Ham.PubSub, @topic, :shelf_changed)
    result
  end

  defp notify(result), do: result

  ## Reading the shelf

  @sorts ~w(shelf recent name)

  @doc "The allowed shelf orderings."
  def sorts, do: @sorts

  @doc """
  Lists kept stations.

    * `sort: "shelf"` (default) – pinned first, then newest first
    * `sort: "recent"` – most recently played first
    * `sort: "name"` – alphabetical
  """
  def list_stations(opts \\ []) do
    Station
    |> order(Keyword.get(opts, :sort, "shelf"))
    |> Repo.all()
  end

  defp order(query, "recent"),
    do: order_by(query, [s], desc_nulls_last: s.last_played_at, desc: s.id)

  defp order(query, "name"), do: order_by(query, [s], asc: fragment("lower(?)", s.name))
  defp order(query, _shelf), do: order_by(query, [s], desc: s.pinned, desc: s.id)

  @doc """
  Filters an already loaded list by a free-text `query` (name, country, tags,
  note) and an exact `tag`. Both are optional.
  """
  def filter_stations(stations, query, tag) do
    q = query |> Sanitize.text() |> then(&(&1 && String.downcase(&1)))
    tag = Sanitize.text(tag)

    Enum.filter(stations, fn s ->
      (is_nil(q) or matches?(s, q)) and (is_nil(tag) or tag in Station.tag_list(s))
    end)
  end

  defp matches?(station, q) do
    [station.name, station.country, station.tags, station.note]
    |> Enum.any?(&(is_binary(&1) and String.contains?(String.downcase(&1), q)))
  end

  @doc "The most common tags across `stations`, as `{tag, count}`."
  def top_tags(stations, limit \\ 8) do
    stations
    |> Enum.flat_map(&Station.tag_list/1)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {tag, n} -> {-n, tag} end)
    |> Enum.take(limit)
  end

  def get_station(id), do: Repo.get(Station, id)
  def get_station!(id), do: Repo.get!(Station, id)

  @doc "Finds the kept station matching a broadcast (by UUID, then by stream URL)."
  def find_station(%Broadcast{uuid: uuid, stream_url: url}) do
    (uuid && Repo.get_by(Station, station_uuid: uuid)) || Repo.get_by(Station, stream_url: url)
  end

  @doc """
  A lookup of everything on the shelf, for marking directory results as kept.
  Use with `kept?/2`.
  """
  def shelf_index do
    from(s in Station, select: {s.station_uuid, s.stream_url})
    |> Repo.all()
    |> Enum.reduce(MapSet.new(), fn {uuid, url}, acc ->
      acc
      |> MapSet.put({:url, url})
      |> then(&if(uuid, do: MapSet.put(&1, {:uuid, uuid}), else: &1))
    end)
  end

  @doc "True when the broadcast is on the shelf according to `index`."
  def kept?(index, %Broadcast{uuid: uuid, stream_url: url}) do
    MapSet.member?(index, {:url, url}) or
      (is_binary(uuid) and MapSet.member?(index, {:uuid, uuid}))
  end

  def kept?(_index, nil), do: false

  ## Changing the shelf

  def change_station(%Station{} = station, attrs \\ %{}), do: Station.changeset(station, attrs)

  def create_station(attrs) do
    %Station{} |> Station.changeset(attrs) |> Repo.insert() |> notify()
  end

  def update_station(%Station{} = station, attrs) do
    station |> Station.changeset(attrs) |> Repo.update() |> notify()
  end

  def delete_station(%Station{} = station), do: station |> Repo.delete() |> notify()

  @doc """
  Puts a deleted station back exactly as it was (same pin, play count and
  shelf position), for "Undo".
  """
  def restore_station(%Station{} = deleted) do
    deleted
    |> Map.put(:id, nil)
    |> Ecto.put_meta(state: :built)
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:stream_url)
    |> Ecto.Changeset.unique_constraint(:station_uuid)
    |> Repo.insert()
    |> notify()
  end

  def toggle_pin(%Station{} = station) do
    station |> Ecto.Changeset.change(pinned: !station.pinned) |> Repo.update() |> notify()
  end

  @doc """
  Keeps a broadcast on the shelf, or lets it go if it is already there.
  Returns `{:ok, :kept | :released, station}` or `{:error, changeset}`.
  """
  def toggle_kept(%Broadcast{} = broadcast) do
    case find_station(broadcast) do
      nil ->
        with {:ok, station} <-
               broadcast |> Station.directory_changeset() |> Repo.insert() |> notify() do
          {:ok, :kept, station}
        end

      station ->
        with {:ok, station} <- delete_station(station), do: {:ok, :released, station}
    end
  end

  @doc "Bumps the play count of a kept station. A no-op for anything else."
  def record_play(%Broadcast{station_id: nil}), do: :ok

  def record_play(%Broadcast{station_id: id}) do
    case get_station(id) do
      nil -> :ok
      station -> station |> Station.played_changeset() |> Repo.update() |> notify()
    end
  end

  ## The world dial

  defdelegate search_directory(filters), to: Directory, as: :search
  defdelegate list_countries(), to: Directory, as: :countries
end
