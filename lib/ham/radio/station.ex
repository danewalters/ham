defmodule Ham.Radio.Station do
  @moduledoc """
  A station kept on the listener's shelf (a favorite), persisted in SQLite.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Ham.Radio.Sanitize

  schema "stations" do
    field :name, :string
    field :stream_url, :string
    field :station_uuid, :string
    field :homepage, :string
    field :favicon, :string
    field :country, :string
    field :country_code, :string
    field :language, :string
    field :tags, :string
    field :codec, :string
    field :bitrate, :integer, default: 0
    field :note, :string
    field :pinned, :boolean, default: false
    field :play_count, :integer, default: 0
    field :last_played_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  # Only what a listener can type into the station form.
  @form_fields ~w(name stream_url homepage country country_code tags note pinned)a

  @doc "Changeset for the add / edit form."
  def changeset(%__MODULE__{} = station, attrs) do
    station
    |> cast(attrs, @form_fields)
    |> normalize()
    |> validate()
  end

  @doc """
  Changeset for keeping a station found on the world dial. Every value is
  set programmatically from an already-sanitized `Ham.Radio.Broadcast`.
  """
  def directory_changeset(%Ham.Radio.Broadcast{} = b) do
    %__MODULE__{}
    |> change(%{
      name: b.name,
      stream_url: b.stream_url,
      station_uuid: b.uuid,
      homepage: b.homepage,
      favicon: b.favicon,
      country: b.country,
      country_code: b.country_code,
      language: b.language,
      tags: join_tags(b.tags),
      codec: b.codec,
      bitrate: b.bitrate
    })
    |> validate()
  end

  @doc "Records that the station was tuned in."
  def played_changeset(%__MODULE__{} = station, now \\ DateTime.utc_now(:second)) do
    change(station, play_count: station.play_count + 1, last_played_at: now)
  end

  @doc "The station's tags as a list."
  def tag_list(%__MODULE__{tags: tags}), do: Sanitize.tags(tags)

  defp normalize(changeset) do
    changeset
    |> update_change(:name, &Sanitize.text/1)
    |> update_change(:stream_url, &Sanitize.text/1)
    |> update_change(:homepage, &Sanitize.text/1)
    |> update_change(:country, &Sanitize.text(&1, 60))
    |> update_change(:country_code, &Sanitize.code(&1, 2))
    |> update_change(:tags, &(&1 |> Sanitize.tags() |> join_tags()))
    |> update_change(:note, &Sanitize.text/1)
  end

  defp validate(changeset) do
    changeset
    |> validate_required([:name, :stream_url], message: "can't be blank")
    |> validate_length(:name, max: 120)
    |> validate_length(:note, max: 280)
    |> validate_format(:country_code, ~r/^[A-Z]{2}$/, message: "use a two-letter code, like CN")
    |> validate_url(:stream_url, "must be an http:// or https:// stream address")
    |> validate_url(:homepage, "must be an http:// or https:// address")
    |> unique_constraint(:stream_url, message: "is already on your shelf")
    |> unique_constraint(:station_uuid, message: "is already on your shelf")
  end

  defp validate_url(changeset, field, message) do
    validate_change(changeset, field, fn ^field, value ->
      if Sanitize.http_url?(value), do: [], else: [{field, message}]
    end)
  end

  defp join_tags([]), do: nil
  defp join_tags(tags), do: Enum.join(tags, ", ")
end
