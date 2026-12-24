defmodule Episodical.Repo.Migrations.AddIgnoredFoldersToPaths do
  use Ecto.Migration

  # Folders under a Path that shouldn't be offered as new Episodics.
  def change do
    alter table(:paths) do
      add :ignored_folders, {:array, :string}, null: false, default: "[]"
    end
  end
end
