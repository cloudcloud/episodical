defmodule Episodical.Repo.Migrations.IndexArtistDiscography do
  use Ecto.Migration

  # Refreshing an Artist updates its albums and songs in place by their
  # provider ids, which needs them to be unique within their parent.
  def change do
    create unique_index(:artist_albums, [:artist_id, :external_id])
    create unique_index(:artist_songs, [:artist_album_id, :external_id])
  end
end
