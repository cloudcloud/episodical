defmodule Episodical.Repo.Migrations.CreatePathFolders do
  use Ecto.Migration

  # Folders found under a Path that no Episodic matches, recorded by a Path
  # check. The ignored folders from paths.ignored_folders move here as rows
  # with is_ignored set, and that column goes.
  def up do
    create table(:path_folders, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :path_id, references(:paths, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :title, :string, null: false
      add :is_ignored, :boolean, null: false, default: false
      add :first_seen_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:path_folders, [:path_id, :name])

    execute(fn ->
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      %{rows: rows} =
        repo().query!(
          "SELECT paths.id, folder.value FROM paths, json_each(paths.ignored_folders) AS folder"
        )

      for [path_id, name] <- rows do
        repo().query!(
          """
          INSERT INTO path_folders
            (id, path_id, name, title, is_ignored, first_seen_at, inserted_at, updated_at)
          VALUES (?, ?, ?, ?, 1, ?, ?, ?)
          """,
          [Ecto.UUID.generate(), path_id, name, name, now, now, now]
        )
      end
    end)

    alter table(:paths) do
      remove :ignored_folders
    end
  end

  def down do
    alter table(:paths) do
      add :ignored_folders, {:array, :string}, null: false, default: "[]"
    end

    execute("""
    UPDATE paths SET ignored_folders = COALESCE(
      (SELECT json_group_array(name) FROM path_folders
       WHERE path_folders.path_id = paths.id AND is_ignored = 1),
      '[]')
    """)

    drop table(:path_folders)
  end
end
