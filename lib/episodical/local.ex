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
      # Episodics reference paths without a cascade, so detach them first.
      from(e in Model.Episodic, where: e.path_id == ^path.id)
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
  Stops offering `folder` as a new Episodic on the Path's page.
  """
  @spec ignore_folder(Local.Path.t(), String.t()) ::
          {:ok, Local.Path.t()} | {:error, Ecto.Changeset.t()}
  def ignore_folder(%Local.Path{} = path, folder) do
    path
    |> Ecto.Changeset.change(ignored_folders: Enum.uniq(path.ignored_folders ++ [folder]))
    |> Repo.update()
  end

  @doc """
  Offers an ignored `folder` as a new Episodic again.
  """
  @spec unignore_folder(Local.Path.t(), String.t()) ::
          {:ok, Local.Path.t()} | {:error, Ecto.Changeset.t()}
  def unignore_folder(%Local.Path{} = path, folder) do
    path
    |> Ecto.Changeset.change(ignored_folders: List.delete(path.ignored_folders, folder))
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
  Lists the folders directly under a Path that look like Episodics not loaded
  yet, each with the title an Episodic for it would need.

  A folder is a candidate when its title can be read back from the first part
  of the `episodic_path_layout` config, a scan for an Episodic with that title
  would find video files in it, no Episodic on this Path already matches it,
  and it isn't one of the Path's ignored folders. Returns `{:error, reason}` when the Path can't be read or the configs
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
      claimed =
        Enum.flat_map(path.episodics, fn episodic ->
          case Local.Path.use_path_layout(config, episodic) do
            {:ok, [first | _]} -> [first]
            {:error, _} -> []
          end
        end)

      candidates =
        names
        |> Enum.sort()
        |> Enum.reject(&(&1 in path.ignored_folders))
        |> Enum.reject(fn name -> Enum.any?(claimed, &Regex.match?(&1, name)) end)
        |> Enum.filter(&File.dir?(Path.join(path.name, &1)))
        |> Enum.flat_map(&episodic_candidate(path, config, video_extensions, &1))

      {:ok, candidates}
    end
  end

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
