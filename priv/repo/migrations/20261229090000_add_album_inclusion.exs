defmodule Episodical.Repo.Migrations.AddAlbumInclusion do
  use Ecto.Migration

  # An Artist's albums now include its EPs, live albums, compilations and the
  # like, recorded with their type. Only included albums have their songs
  # loaded and files scanned; studio albums and EPs are included by default,
  # and others once chosen. Albums already stored were all studio albums.
  def change do
    alter table(:artist_albums) do
      add :album_type, :string, default: "Album", null: false
      add :is_included, :boolean, default: true, null: false
    end
  end
end
