import Ecto.Query

alias Episodical.Repo
alias Episodical.Model.Config

config = [
  %{
    name: "episodical_language",
    value: "eng",
    is_active: true
  },
  %{
    # The filename pattern is matched against each file's name (without its
    # folders) and must expose named capture groups `season` and `episode`.
    # The episode group may cover several episodes (S01E02E03);
    # Episodical.Model.file_find_matching_episode/3 uses them to map found
    # files onto known episodes. Text between the episode and the extension,
    # such as an episode title or release details, is allowed.
    name: "episodic_filename_pattern",
    value: ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)(?:\\..*)?\\.([a-z0-9]+)$",
    is_active: true
  },
  %{
    name: "episodic_path_layout",
    value: ":upper_word_title/:upper_word_season/:files",
    is_active: true
  },
  %{
    # Only files with one of these extensions are scanned as episodes, compared
    # case-insensitively; subtitles, artwork, and .nfo files are skipped.
    # Separate extensions with commas or spaces; leading dots are optional.
    name: "episodic_video_extensions",
    value:
      "3gp, avi, divx, flv, m2ts, m4v, mkv, mov, mp4, mpeg, mpg, mts, ogm, ogv, ts, vob, webm, wmv",
    is_active: true
  },
  %{
    # Only files with one of these extensions are scanned as an Artist's
    # songs, compared case-insensitively; artwork, playlists, and .cue or .log
    # files are skipped.
    name: "artist_audio_extensions",
    value: "aac, aif, aiff, alac, ape, flac, m4a, mp3, ogg, opus, wav, wma",
    is_active: true
  },
  %{
    name: "episodic_auto_update_interval",
    value: "24",
    is_active: true
  }
]

# Idempotent: only insert config rows that are not already present, so running
# the seeds repeatedly (e.g. as part of the test setup) never creates duplicates.
existing_names = Repo.all(from(c in Config, select: c.name)) |> MapSet.new()

config
|> Enum.reject(&MapSet.member?(existing_names, &1[:name]))
|> Enum.each(fn data ->
  Repo.insert!(%Config{name: data[:name], value: data[:value], is_active: data[:is_active]})
end)
