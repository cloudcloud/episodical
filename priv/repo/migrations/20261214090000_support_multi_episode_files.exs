defmodule Episodical.Repo.Migrations.SupportMultiEpisodeFiles do
  use Ecto.Migration

  # A file covering several episodes (S01E02E03) is stored as one row per
  # episode, so a file's name is now unique per episode rather than overall.
  #
  # The default filename pattern is also moved to one whose episode group
  # captures every episode number. Installs using the previous default (as set
  # by the last migration) are upgraded; customised patterns are left alone.
  @single ".+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)"
  @multi ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)\\.([a-z0-9]+)"

  def up do
    drop unique_index(:files, [:name])
    create unique_index(:files, [:name, :episode_id])

    execute(fn -> replace_pattern(@single, @multi) end)
  end

  def down do
    drop unique_index(:files, [:name, :episode_id])
    create unique_index(:files, [:name])

    execute(fn -> replace_pattern(@multi, @single) end)
  end

  defp replace_pattern(from, to) do
    repo().query!(
      "UPDATE config SET value = ? WHERE name = 'episodic_filename_pattern' AND value = ?",
      [to, from]
    )
  end
end
