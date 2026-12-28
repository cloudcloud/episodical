defmodule Episodical.Repo.Migrations.AddDefaultMusicbrainzProvider do
  use Ecto.Migration

  # MusicBrainz needs no access key, so every install gets it as an Artist
  # provider rather than having to add it by hand. Installs that already
  # have a musicbrainz provider keep theirs.
  @name "MusicBrainz"
  @base_url "https://musicbrainz.org"

  def up do
    execute(fn ->
      now = DateTime.utc_now()

      repo().query!(
        """
        INSERT INTO providers (id, name, base_url, model_type, service_type, inserted_at, updated_at)
        SELECT ?, ?, ?, 'artist', 'musicbrainz', ?, ?
        WHERE NOT EXISTS (SELECT 1 FROM providers WHERE service_type = 'musicbrainz')
        """,
        [Ecto.UUID.generate(), @name, @base_url, now, now]
      )
    end)
  end

  # Removes the default provider only while no Artist is linked to it.
  def down do
    execute(fn ->
      repo().query!(
        """
        DELETE FROM providers
        WHERE service_type = 'musicbrainz' AND name = ? AND base_url = ?
          AND NOT EXISTS (SELECT 1 FROM artists WHERE artists.provider_id = providers.id)
        """,
        [@name, @base_url]
      )
    end)
  end
end
