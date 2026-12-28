defmodule Episodical.Local.Path do
  use Ecto.Schema
  import Ecto.Changeset

  require Logger

  alias Episodical.Model

  @type t :: %__MODULE__{
          id: binary,
          name: String.t(),
          last_checked_at: DateTime.t(),
          should_auto_check: bool(),
          folders: list(Episodical.Local.PathFolder.t()),
          files: list(Episodical.Local.File.t()),
          episodics: list(Episodical.Model.Episodic.t()),
          artists: list(Episodical.Model.Artist.t()),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "paths" do
    field :name, :string
    field :last_checked_at, :utc_datetime_usec
    field :should_auto_check, :boolean, default: false

    has_many :files, Episodical.Local.File
    has_many :episodics, Episodical.Model.Episodic
    has_many :artists, Episodical.Model.Artist
    has_many :folders, Episodical.Local.PathFolder

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(path, attrs) do
    path
    |> cast(attrs, [:name, :last_checked_at, :should_auto_check])
    |> validate_required([:name, :should_auto_check])
  end

  @doc """
  Builds the folder-by-folder patterns for where an Episodic's files live, from
  the `episodic_path_layout` config (for example
  `:upper_word_title/:upper_word_season/:files`).

  The layout is split on `/`, and each part becomes an anchored regex that a
  name at that depth below the Path must match: folders for every part but the
  last, and files for the last. Title placeholders are filled with the
  Episodic's title, escaped so punctuation in a title is matched literally.
  """
  @spec use_path_layout(Model.Config.t(), Model.Episodic.t()) ::
          {:ok, [Regex.t()]} | {:error, term()}
  def use_path_layout(%Model.Config{} = path_config, %Model.Episodic{} = episodic) do
    path_config.value
    |> String.split("/", trim: true)
    |> Enum.reduce_while({:ok, []}, fn part, {:ok, acc} ->
      case Regex.compile("^#{expand_layout_part(part, episodic.title)}$") do
        {:ok, regex} -> {:cont, {:ok, [regex | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, []} -> {:error, :empty_layout}
      {:ok, parts} -> {:ok, Enum.reverse(parts)}
      {:error, reason} -> {:error, reason}
    end
  end

  # Each title placeholder, with how a folder name written by it reads back as
  # a title: separators become spaces, and lowercased words are capitalised.
  @title_placeholders [
    {":upper_snake_word_title", "_", false},
    {":upper_camel_word_title", "-", false},
    {":lower_snake_word_title", "_", true},
    {":lower_camel_word_title", "-", true},
    {":upper_word_title", nil, false},
    {":lower_word_title", nil, true}
  ]

  @doc """
  Reads the title an Episodic would have for `folder` to be its first layout
  folder, the reverse of how use_path_layout/2 fills in title placeholders. For
  example, with `:lower_snake_word_title/...` the folder `breaking_bad` reads
  as "Breaking Bad".

  Returns `:error` when the layout's first part has no title placeholder or
  `folder` doesn't fit it.
  """
  @spec title_from_folder(Model.Config.t(), String.t()) :: {:ok, String.t()} | :error
  def title_from_folder(%Model.Config{value: value}, folder) do
    first = value |> String.split("/", trim: true) |> List.first("")

    with {placeholder, separator, capitalise?} <-
           Enum.find(@title_placeholders, :error, fn {p, _, _} -> String.contains?(first, p) end),
         [before, rest] <- String.split(first, placeholder, parts: 2),
         {:ok, regex} <-
           Regex.compile(
             "^#{expand_layout_part(before, "")}(?<title>.+)#{expand_layout_part(rest, "")}$"
           ),
         %{"title" => raw} <- Regex.named_captures(regex, folder) do
      title = if separator, do: String.replace(raw, separator, " "), else: raw

      title =
        if capitalise?,
          do: title |> String.split(" ") |> Enum.map_join(" ", &String.capitalize/1),
          else: title

      {:ok, title}
    else
      _ -> :error
    end
  end

  defp expand_layout_part(part, title) do
    lower = String.downcase(title)

    part
    |> String.replace(":upper_word_title", Regex.escape(title))
    |> String.replace(":lower_word_title", Regex.escape(lower))
    |> String.replace(":upper_snake_word_title", Regex.escape(String.replace(title, " ", "_")))
    |> String.replace(":upper_camel_word_title", Regex.escape(String.replace(title, " ", "-")))
    |> String.replace(":lower_snake_word_title", Regex.escape(String.replace(lower, " ", "_")))
    |> String.replace(":lower_camel_word_title", Regex.escape(String.replace(lower, " ", "-")))
    |> String.replace(":upper_word_season", "Season \\d+")
    |> String.replace(":numerical_season", "\\d+")
    |> String.replace(":numerical_prefix_season", "\\d+")
    |> String.replace(":files", "(.+)")
  end

  @doc """
  Finds the files below a Path that match `layout`, the patterns built by
  use_path_layout/2.

  Only folders whose names match the pattern for their depth are opened, so the
  rest of the Path (such as other series) is never read, and the walk can go no
  deeper than the layout. Only files whose extension is in `video_extensions`
  (lowercase with a leading dot, as from Model.Config.video_extensions/1) are
  returned, compared case-insensitively, so subtitles, artwork, and .nfo files
  are skipped. They include symlinks, even broken ones. Folders that can't be
  read are skipped with a warning. Paths are returned sorted.
  """
  @spec find_matching_files(t(), [Regex.t()], [String.t()]) :: {:ok, [String.t()]}
  def find_matching_files(%__MODULE__{name: base}, [_ | _] = layout, video_extensions) do
    {:ok, base |> walk_layout(layout, video_extensions) |> Enum.sort()}
  end

  defp walk_layout(dir, [last], video_extensions) do
    dir
    |> matching_entries(last)
    |> Enum.filter(&(video?(&1, video_extensions) and file?(&1)))
  end

  defp walk_layout(dir, [part | rest], video_extensions) do
    dir
    |> matching_entries(part)
    |> Enum.filter(&File.dir?/1)
    |> Enum.flat_map(&walk_layout(&1, rest, video_extensions))
  end

  defp matching_entries(dir, pattern) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.filter(&Regex.match?(pattern, &1))
        |> Enum.map(&Elixir.Path.join(dir, &1))

      {:error, reason} ->
        Logger.warning("Skipping unreadable folder #{dir}: #{inspect(reason)}")
        []
    end
  end

  defp video?(path, video_extensions) do
    String.downcase(Elixir.Path.extname(path)) in video_extensions
  end

  # A regular file, or a symlink that doesn't lead to a folder.
  defp file?(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular}} -> true
      {:ok, %File.Stat{type: :symlink}} -> not File.dir?(path)
      _ -> false
    end
  end
end
