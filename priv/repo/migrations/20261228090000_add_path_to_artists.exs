defmodule Episodical.Repo.Migrations.AddPathToArtists do
  use Ecto.Migration

  # Artists find their files below a Path, the same way Episodics do.
  def change do
    alter table(:artists) do
      add :path_id, references(:paths, on_delete: :nothing, type: :binary_id)
    end
  end
end
