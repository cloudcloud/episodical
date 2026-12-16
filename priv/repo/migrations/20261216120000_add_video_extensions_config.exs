defmodule Episodical.Repo.Migrations.AddVideoExtensionsConfig do
  use Ecto.Migration

  # The video file extensions a scan accepts moved from code into the
  # `episodic_video_extensions` config. Seeding never runs on an existing
  # install, so add the default row (matching priv/repo/seeds.exs) wherever it
  # is missing; scans need it.
  @name "episodic_video_extensions"
  @default "3gp, avi, divx, flv, m2ts, m4v, mkv, mov, mp4, mpeg, mpg, mts, ogm, ogv, ts, vob, webm, wmv"

  def up do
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

  # Removes the row only while it still holds the default; a customised list
  # is kept.
  def down do
    execute(fn ->
      repo().query!("DELETE FROM config WHERE name = ? AND value = ?", [@name, @default])
    end)
  end
end
