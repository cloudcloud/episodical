defmodule Episodical.Local do
  @moduledoc """
  The Local context.
  """

  import Ecto.Query, warn: false

  require Logger

  alias Episodical.Repo
  alias Episodical.Local
  alias Episodical.Model

  @doc """
  Returns a map of path id to name for the given ids. Ids that are not valid
  UUIDs, or that don't match an existing path, are left out.
  """
  @spec path_names([binary]) :: %{binary => String.t()}
  def path_names(ids) do
    case Enum.filter(ids, &match?({:ok, _}, Ecto.UUID.cast(&1))) do
      [] ->
        %{}

      valid_ids ->
        Local.Path
        |> where([p], p.id in ^valid_ids)
        |> select([p], {p.id, p.name})
        |> Repo.all()
        |> Map.new()
    end
  end

  @doc """
  Returns the list of paths.
  """
  @spec list_paths() :: [Local.Path.t()]
  def list_paths do
    Repo.all(Local.Path)
  end

  @doc """
  Gets a single path.

  Raises `Ecto.NoResultsError` if the Local.Path does not exist.
  """
  @spec get_path!(String.t()) :: Local.Path.t()
  def get_path!(id), do: Repo.get!(Local.Path, id)

  @doc """
  Creates a path.
  """
  @spec create_path(map) :: {:ok, Local.Path.t()} | {:error, Ecto.Changeset.t()}
  def create_path(attrs \\ %{}) do
    %Local.Path{}
    |> Local.Path.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a path.
  """
  @spec update_path(Local.Path.t(), map) :: {:ok, Local.Path.t()} | {:error, Ecto.Changeset.t()}
  def update_path(%Local.Path{} = path, attrs) do
    path
    |> Local.Path.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a path. Any episodics using it are detached from it first.
  """
  @spec delete_path(Local.Path.t()) :: {:ok, Local.Path.t()} | {:error, Ecto.Changeset.t()}
  def delete_path(%Local.Path{} = path) do
    Repo.transaction(fn ->
      # Episodics and Artists reference paths without a cascade, so detach
      # them first.
      from(e in Model.Episodic, where: e.path_id == ^path.id)
      |> Repo.update_all(set: [path_id: nil])

      from(a in Model.Artist, where: a.path_id == ^path.id)
      |> Repo.update_all(set: [path_id: nil])

      case Repo.delete(path) do
        {:ok, path} -> path
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking path changes.
  """
  @spec change_path(Local.Path.t(), map) :: Ecto.Changeset.t()
  def change_path(%Local.Path{} = path, attrs \\ %{}) do
    Local.Path.changeset(path, attrs)
  end

  @doc """
  Returns the Paths with auto-check enabled, which the UpdateScheduler checks
  for new folders on every sweep.
  """
  @spec list_auto_check_paths() :: [Local.Path.t()]
  def list_auto_check_paths do
    Repo.all(from p in Local.Path, where: p.should_auto_check == true)
  end

  @doc """
  Starts a background check of a Path for folders not loaded yet. The result
  is recorded on the Audit page.
  """
  @spec enqueue_path_check(String.t()) :: term()
  def enqueue_path_check(path_id) do
    Que.add(Episodical.Workers.PathCheck, %{"id" => path_id})
  end

  @doc """
  Checks a Path for folders not loaded yet (see list_episodic_candidates/1)
  and records them as its folders, then sets the Path's last_checked_at.

  A folder found again keeps the date it was first seen. A folder no longer
  found is forgotten, unless it's ignored: ignored folders are kept so they
  aren't offered again. Returns the number of folders found that aren't
  ignored.
  """
  @spec check_path(Local.Path.t()) :: {:ok, non_neg_integer()} | {:error, String.t()}
  def check_path(%Local.Path{} = path) do
    with {:ok, candidates} <- list_episodic_candidates(path) do
      now = DateTime.utc_now()
      timestamp = DateTime.truncate(now, :second)
      names = Enum.map(candidates, & &1.folder)

      rows =
        Enum.map(candidates, fn candidate ->
          %{
            id: Ecto.UUID.generate(),
            path_id: path.id,
            name: candidate.folder,
            title: candidate.title,
            first_seen_at: now,
            inserted_at: timestamp,
            updated_at: timestamp
          }
        end)

      Repo.transaction(fn ->
        from(f in Local.PathFolder,
          where: f.path_id == ^path.id and not f.is_ignored and f.name not in ^names
        )
        |> Repo.delete_all()

        Repo.insert_all(Local.PathFolder, rows,
          on_conflict: {:replace, [:title, :updated_at]},
          conflict_target: [:path_id, :name]
        )

        path |> Ecto.Changeset.change(last_checked_at: now) |> Repo.update!()

        Repo.aggregate(
          from(f in Local.PathFolder, where: f.path_id == ^path.id and not f.is_ignored),
          :count
        )
      end)
    end
  end

  @doc """
  Returns the folders the last check of a Path recorded, sorted by name: the
  `candidates` to offer as new Episodics and the `ignored` ones. A candidate
  that an Episodic on the Path has matched since that check isn't offered.
  """
  @spec list_path_folders(Local.Path.t()) :: %{
          candidates: [Local.PathFolder.t()],
          ignored: [Local.PathFolder.t()]
        }
  def list_path_folders(%Local.Path{} = path) do
    path = Repo.preload(path, :episodics)
    claimed = claimed_patterns(path, Model.get_config_by_name("episodic_path_layout"))

    {ignored, candidates} =
      from(f in Local.PathFolder, where: f.path_id == ^path.id, order_by: f.name)
      |> Repo.all()
      |> Enum.split_with(& &1.is_ignored)

    %{
      candidates: Enum.reject(candidates, &claimed?(claimed, &1.name)),
      ignored: ignored
    }
  end

  @doc """
  Gets a folder recorded on the Path with id `path_id`.

  Raises `Ecto.NoResultsError` if the Path has no such folder.
  """
  @spec get_path_folder!(String.t(), String.t()) :: Local.PathFolder.t()
  def get_path_folder!(path_id, id), do: Repo.get_by!(Local.PathFolder, id: id, path_id: path_id)

  @doc """
  Sets whether a Path's folder is ignored. An ignored folder isn't offered as
  a new Episodic, and later checks keep it ignored.
  """
  @spec set_path_folder_ignored(Local.PathFolder.t(), boolean()) ::
          {:ok, Local.PathFolder.t()} | {:error, Ecto.Changeset.t()}
  def set_path_folder_ignored(%Local.PathFolder{} = folder, ignored?) do
    folder
    |> Ecto.Changeset.change(is_ignored: ignored?)
    |> Repo.update()
  end

  @doc """
  Returns the list of files.
  """
  @spec list_files() :: [Local.File.t()]
  def list_files do
    Repo.all(Local.File)
    |> Enum.map(fn x -> Repo.preload(x, [:episode, :episodic, :path]) end)
  end

  @doc """
  Gets a single file.

  Raises `Ecto.NoResultsError` if the Local.File does not exist.
  """
  @spec get_file!(String.t()) :: Local.File.t()
  def get_file!(id), do: Repo.get!(Local.File, id)

  @doc """
  Creates a file.
  """
  @spec create_file(map) :: {:ok, Local.File.t()} | {:error, Ecto.Changeset.t()}
  def create_file(attrs \\ %{}) do
    %Local.File{}
    |> Local.File.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Saves a file against an episode, updating the existing row for that file name
  and episode if there is one. A file covering several episodes has a row for
  each of them.
  """
  @spec get_or_insert_file(map) :: {:ok, Local.File.t()} | {:error, Ecto.Changeset.t()}
  def get_or_insert_file(attrs) do
    %Local.File{}
    |> Local.File.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:name, :episode_id],
      returning: true
    )
  end

  @doc """
  Updates a file.
  """
  @spec update_file(Local.File.t(), map) :: {:ok, Local.File.t()} | {:error, Ecto.Changeset.t()}
  def update_file(%Local.File{} = file, attrs) do
    file
    |> Local.File.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a file.
  """
  @spec delete_file(Local.File.t()) :: {:ok, Local.File.t()} | {:error, Ecto.Changeset.t()}
  def delete_file(%Local.File{} = file) do
    Repo.delete(file)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking file changes.
  """
  @spec change_file(Local.File.t(), map) :: Ecto.Changeset.t()
  def change_file(%Local.File{} = file, attrs \\ %{}) do
    Local.File.changeset(file, attrs)
  end

  @doc """
  Takes an episodic with an associated path and discovers the files on disk that
  belong to it, linking each found file to its episode.

  Folders are found with the `episodic_path_layout` config, only files with an
  extension listed in `episodic_video_extensions` are considered, and each
  file's name (without its folders) is matched against
  `episodic_filename_pattern`.

  Returns `{:ok, count}` where count is the number of files matched to known
  episodes, or `{:error, reason}` when discovery cannot proceed: no usable path
  associated, the path location does not exist, or a configured pattern or
  extension list is not usable.
  """
  @spec discover_files(Model.Episodic.t()) :: {:ok, non_neg_integer()} | {:error, String.t()}
  def discover_files(%Model.Episodic{} = episodic) do
    with {:ok, base_dir} <- fetch_base_dir(episodic),
         true <- File.dir?(base_dir),
         {:ok, layout} <- build_layout(episodic),
         {:ok, file_match} <- build_filename_pattern(),
         {:ok, video_extensions} <- build_video_extensions() do
      log_scan_patterns(episodic, base_dir, layout, file_match)
      {:ok, files} = Local.Path.find_matching_files(episodic.path, layout, video_extensions)
      match_file_to_episode(episodic, file_match, files)
    else
      {:error, reason} -> {:error, reason}
      false -> {:error, "Path is not a valid location."}
    end
  end

  @doc """
  Takes an Artist with an associated Path, preloaded with the albums to match
  (its included ones) and their songs, and links the audio files on disk to the songs they hold.

  The Artist's folder is the folder directly under the Path named like the
  Artist (or the Path itself, when it's named like the Artist), compared
  ignoring case, punctuation and a leading "The". Every file in it, at any
  depth, with an extension listed in `artist_audio_extensions` is matched:

    * to the album whose title appears in the folders between the Artist's
      folder and the file, such as `Low/1999 - Secret Name/`, and
    * to the song on that album whose title appears in the file's name, such
      as `03 - Two-Step.flac`, or failing that whose track number the name
      starts with.

  The longest matching title wins, so a song "Fly" doesn't take "Fly Away".

  Returns `{:ok, count}` where count is the number of files matched to songs,
  or `{:error, reason}` when the scan can't proceed: no usable Path, no
  folder for the Artist, or an unusable extension list.
  """
  @spec discover_artist_files(Model.Artist.t()) ::
          {:ok, non_neg_integer()} | {:error, String.t()}
  def discover_artist_files(%Model.Artist{} = artist) do
    with %Local.Path{name: base_dir} = path when is_binary(base_dir) <-
           artist.path || {:error, "Artist is not associated with a path."},
         true <- File.dir?(base_dir) || {:error, "Path is not a valid location."},
         {:ok, artist_dir} <- find_artist_dir(base_dir, artist.name),
         {:ok, extensions} <- build_audio_extensions() do
      Logger.info("Scanning #{artist_dir} for songs by \"#{artist.name}\"")

      results =
        artist_dir
        |> list_files_within(extensions)
        |> Enum.flat_map(fn file ->
          case match_song(artist.albums, Path.relative_to(file, artist_dir)) do
            nil -> []
            song -> [{file, save_song_file(artist, path, song, file)}]
          end
        end)

      case Enum.reject(results, &match?({_, :ok}, &1)) do
        [] ->
          {:ok, length(results)}

        [{file, {:error, reason}} | _] = failures ->
          Logger.error("Could not save #{length(failures)} matched file(s): #{inspect(failures)}")

          {:error,
           "#{length(results) - length(failures)} matched file(s) saved, but " <>
             "#{length(failures)} couldn't be saved. First failure, #{file}: #{reason}"}
      end
    end
  end

  defp find_artist_dir(base_dir, name) do
    wanted = normalize_name(name)

    cond do
      normalize_name(Path.basename(base_dir)) == wanted ->
        {:ok, base_dir}

      dir = base_dir |> File.ls!() |> Enum.sort() |> Enum.find(&(normalize_name(&1) == wanted)) ->
        if File.dir?(Path.join(base_dir, dir)),
          do: {:ok, Path.join(base_dir, dir)},
          else: {:error, "No folder for \"#{name}\" in #{base_dir}."}

      true ->
        {:error, "No folder for \"#{name}\" in #{base_dir}."}
    end
  end

  defp list_files_within(dir, extensions) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.sort()
        |> Enum.flat_map(fn name ->
          full = Path.join(dir, name)

          cond do
            File.dir?(full) -> list_files_within(full, extensions)
            String.downcase(Path.extname(name)) in extensions -> [full]
            true -> []
          end
        end)

      {:error, _} ->
        []
    end
  end

  # `relative` is the file's path within the Artist's folder.
  defp match_song(albums, relative) do
    folders = " #{relative |> Path.dirname() |> normalize_name()} "
    file_name = relative |> Path.basename() |> Path.rootname()

    with %{} = album <- longest_match(albums, & &1.title, folders) do
      longest_match(album.songs, & &1.title, " #{normalize_name(file_name)} ") ||
        song_by_track_number(album.songs, file_name)
    end
  end

  defp longest_match(records, title_of, haystack) do
    records
    |> Enum.map(&{&1, normalize_name(title_of.(&1))})
    |> Enum.filter(fn {_record, title} ->
      title != "" and String.contains?(haystack, " #{title} ")
    end)
    |> Enum.max_by(fn {_record, title} -> String.length(title) end, fn -> {nil, nil} end)
    |> elem(0)
  end

  # A name such as "03 - Title" or "03. Title"; a disc and track such as
  # "2-03 Title" doesn't count, since songs are numbered across discs.
  defp song_by_track_number(songs, file_name) do
    case Regex.run(~r/^(\d{1,3})(?![\d-])/, file_name) do
      [_, number] -> Enum.find(songs, &(&1.track_index == String.to_integer(number)))
      nil -> nil
    end
  end

  # Lowercase words without accents or punctuation, and without a leading
  # "The", so "The Beatles", "Beatles" and "beatles" compare equal.
  defp normalize_name(name) do
    name
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace("&", " and ")
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
    |> String.replace_prefix("the ", "")
  end

  defp save_song_file(artist, path, song, file) do
    result =
      %Local.File{}
      |> Local.File.changeset(%{
        "name" => file,
        "artist" => artist,
        "song" => song,
        "path" => path,
        "last_checked_at" => DateTime.utc_now()
      })
      |> Repo.insert(
        on_conflict: {:replace_all_except, [:id, :inserted_at]},
        conflict_target: [:name, :song_id]
      )

    case result do
      {:ok, _file} ->
        :ok

      {:error, changeset} ->
        {:error, inspect(Ecto.Changeset.traverse_errors(changeset, &elem(&1, 0)))}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp build_audio_extensions do
    case Model.get_config_by_name("artist_audio_extensions") do
      %Model.Config{value: value} ->
        case Model.Config.video_extensions_problem(value) do
          nil -> {:ok, Model.Config.video_extensions(value)}
          problem -> {:error, "Invalid artist_audio_extensions configuration: it #{problem}"}
        end

      nil ->
        {:error, "No artist_audio_extensions configuration."}
    end
  end

  @doc """
  Lists the folders directly under a Path that look like Episodics not loaded
  yet, each with the title an Episodic for it would need.

  A folder is a candidate when its title can be read back from the first part
  of the `episodic_path_layout` config, a scan for an Episodic with that title
  would find video files in it, and no Episodic on this Path already matches
  it. Returns `{:error, reason}` when the Path can't be read or the configs
  aren't usable.
  """
  @spec list_episodic_candidates(Local.Path.t()) ::
          {:ok, [%{folder: String.t(), title: String.t()}]} | {:error, String.t()}
  def list_episodic_candidates(%Local.Path{} = path) do
    path = Repo.preload(path, :episodics)

    with {:ok, names} <- list_folder(path.name),
         %Model.Config{} = config <-
           Model.get_config_by_name("episodic_path_layout") ||
             {:error, "No episodic_path_layout configuration."},
         {:ok, video_extensions} <- build_video_extensions() do
      claimed = claimed_patterns(path, config)

      candidates =
        names
        |> Enum.sort()
        |> Enum.reject(&claimed?(claimed, &1))
        |> Enum.filter(&File.dir?(Path.join(path.name, &1)))
        |> Enum.flat_map(&episodic_candidate(path, config, video_extensions, &1))

      {:ok, candidates}
    end
  end

  # The first-folder pattern of each Episodic on the Path, which the folders
  # it owns match.
  defp claimed_patterns(_path, nil), do: []

  defp claimed_patterns(path, config) do
    Enum.flat_map(path.episodics, fn episodic ->
      case Local.Path.use_path_layout(config, episodic) do
        {:ok, [first | _]} -> [first]
        {:error, _} -> []
      end
    end)
  end

  defp claimed?(patterns, folder), do: Enum.any?(patterns, &Regex.match?(&1, folder))

  defp list_folder(dir) do
    case File.ls(dir) do
      {:ok, names} -> {:ok, names}
      {:error, _} -> {:error, "Path is not a valid location."}
    end
  end

  defp episodic_candidate(path, config, video_extensions, folder) do
    with {:ok, title} <- Local.Path.title_from_folder(config, folder),
         {:ok, [first | _] = layout} <-
           Local.Path.use_path_layout(config, %Model.Episodic{title: title}),
         true <- Regex.match?(first, folder),
         {:ok, [_ | _]} <- Local.Path.find_matching_files(path, layout, video_extensions) do
      [%{folder: folder, title: title}]
    else
      _ -> []
    end
  end

  # Records exactly what a scan looks for, which is the first thing to check
  # when a scan matches fewer files than expected.
  defp log_scan_patterns(episodic, base_dir, layout, file_match) do
    folders = Enum.map_join(layout, " / ", &Regex.source/1)

    Logger.info(
      "Scanning #{base_dir} for \"#{episodic.title}\": " <>
        "folders matching #{folders}, files matching #{Regex.source(file_match)}"
    )
  end

  defp fetch_base_dir(%Model.Episodic{path: %Local.Path{name: name}}) when is_binary(name) do
    {:ok, name}
  end

  defp fetch_base_dir(_episodic) do
    {:error, "Episodic is not associated with a path."}
  end

  defp build_layout(episodic) do
    config = Model.get_config_by_name!("episodic_path_layout")

    case Local.Path.use_path_layout(config, episodic) do
      {:ok, layout} ->
        {:ok, layout}

      {:error, reason} ->
        {:error, "Invalid episodic_path_layout configuration: #{inspect(reason)}"}
    end
  end

  defp build_filename_pattern do
    pattern =
      Model.get_config_by_name!("episodic_filename_pattern")
      |> Map.fetch!(:value)

    case Model.Config.filename_pattern_problem(pattern) do
      nil -> {:ok, Regex.compile!(pattern)}
      problem -> {:error, "Invalid episodic_filename_pattern configuration: it #{problem}"}
    end
  end

  defp build_video_extensions do
    value =
      Model.get_config_by_name!("episodic_video_extensions")
      |> Map.fetch!(:value)

    case Model.Config.video_extensions_problem(value) do
      nil -> {:ok, Model.Config.video_extensions(value)}
      problem -> {:error, "Invalid episodic_video_extensions configuration: it #{problem}"}
    end
  end

  # Matches each file to an episode, counting the files saved and collecting
  # the ones that matched but couldn't be saved, so a failure is reported
  # rather than counted as a match.
  defp match_file_to_episode(episodic, file_match, files) do
    {count, failures} =
      Enum.reduce(files, {0, []}, fn file, {count, failures} ->
        # The filename pattern applies to the file's name only; the folders it
        # sits in were already matched by the path layout. The full path is
        # still what's stored, so same-named files in different folders differ.
        matches = Regex.named_captures(file_match, Path.basename(file))

        case Model.file_find_matching_episode(episodic, matches, file) do
          true -> {count + 1, failures}
          {:error, reason} -> {count, [{file, reason} | failures]}
          _no_match -> {count, failures}
        end
      end)

    case Enum.reverse(failures) do
      [] ->
        {:ok, count}

      [{file, reason} | _] = failures ->
        Logger.error("Could not save #{length(failures)} matched file(s): #{inspect(failures)}")

        {:error,
         "#{count} matched file(s) saved, but #{length(failures)} couldn't be saved. " <>
           "First failure, #{file}: #{reason}"}
    end
  end
end
