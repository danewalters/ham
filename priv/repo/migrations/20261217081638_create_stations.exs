defmodule Ham.Repo.Migrations.CreateStations do
  use Ecto.Migration

  def change do
    create table(:stations) do
      add :name, :string, null: false
      add :stream_url, :string, null: false
      add :station_uuid, :string
      add :homepage, :string
      add :favicon, :string
      add :country, :string
      add :country_code, :string
      add :language, :string
      add :tags, :string
      add :codec, :string
      add :bitrate, :integer, null: false, default: 0
      add :note, :string
      add :pinned, :boolean, null: false, default: false
      add :play_count, :integer, null: false, default: 0
      add :last_played_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # A favorite *is* a stream: the same URL can only be kept once.
    create unique_index(:stations, [:stream_url])
    create unique_index(:stations, [:station_uuid], where: "station_uuid IS NOT NULL")
  end
end
