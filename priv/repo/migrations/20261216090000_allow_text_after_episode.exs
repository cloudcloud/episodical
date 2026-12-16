defmodule Episodical.Repo.Migrations.AllowTextAfterEpisode do
  use Ecto.Migration

  # The default filename pattern now allows text between the episode and the
  # extension, such as The.Bear.S01E05.Fishfry.1080p.mkv. Installs using the
  # previous default (as set by the last migration) are upgraded; customised
  # patterns are left alone.
  @strict ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)\\.([a-z0-9]+)"
  @relaxed ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)(?:\\..*)?\\.([a-z0-9]+)$"

  def up do
    execute(fn -> replace_pattern(@strict, @relaxed) end)
  end

  def down do
    execute(fn -> replace_pattern(@relaxed, @strict) end)
  end

  defp replace_pattern(from, to) do
    repo().query!(
      "UPDATE config SET value = ? WHERE name = 'episodic_filename_pattern' AND value = ?",
      [to, from]
    )
  end
end
