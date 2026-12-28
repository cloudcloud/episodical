defmodule Episodical.Repo.Migrations.AddArtistFiles do
  use Ecto.Migration

  # Files found for an Artist are linked to it and to the Song they hold, one
  # row per song, as episode files are. Scanning for them needs the audio
  # extensions to accept, so add the default `artist_audio_extensions` row
  # (matching priv/repo/seeds.exs) wherever it is missing.
  @name "artist_audio_extensions"
  @default "aac, aif, aiff, alac, ape, flac, m4a, mp3, ogg, opus, wav, wma"

  def up do
    alter table(:files) do
      add :artist_id, references(:artists, on_delete: :nothing, type: :binary_id)
      add :song_id, references(:artist_songs, on_delete: :nothing, type: :binary_id)
    end

    create unique_index(:files, [:name, :song_id])

    execute(fn ->
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      repo().query!(
        """
        INSERT INTO config (id, name, value, is_active, inserted_at, updated_at)
        SELECT ?, ?, ?, 1, ?, ?
        WHERE NOT EXISTS (SELECT 1 FROM config WHERE name = ?)
        """,
        [Ecto.UUID.generate(), @name, @default, now, now, @name]
      )
    end)
  end

  def down do
    execute(fn ->
      repo().query!("DELETE FROM config WHERE name = ? AND value = ?", [@name, @default])
    end)

    drop unique_index(:files, [:name, :song_id])

    alter table(:files) do
      remove :song_id
      remove :artist_id
    end
  end
end
