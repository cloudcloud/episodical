defmodule Episodical.Repo.Migrations.NameFilenamePatternGroups do
  use Ecto.Migration

  # The original default filename pattern used unnamed groups, but files are
  # matched to episodes through the `season` and `episode` named groups, so
  # with it nothing ever matched. The seeds were corrected, but seeding never
  # updates an existing row; upgrade any install still using the old default.
  # Customised patterns are left alone.
  @old ".+\\.S(\\d+)E(\\d+)\\.([a-z0-9]+)"
  @new ".+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)"

  def up, do: replace_pattern(@old, @new)
  def down, do: replace_pattern(@new, @old)

  defp replace_pattern(from, to) do
    repo().query!(
      "UPDATE config SET value = ? WHERE name = 'episodic_filename_pattern' AND value = ?",
      [to, from]
    )
  end
end
