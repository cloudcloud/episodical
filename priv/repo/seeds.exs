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
    name: "episodic_filename_pattern",
    value: ".+\\.S(\\d+)E(\\d+)\\.([a-z0-9]+)",
    is_active: true
  },
  %{
    name: "episodic_path_layout",
    value: ":upper_word_title/:upper_word_season/:files",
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
