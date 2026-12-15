defmodule Episodical.Workers.EpisodicalUpdate do
  use Que.Worker

  require Logger

  alias Episodical.Repo
  alias Episodical.Model
  alias Episodical.Audit
  alias Episodical.External
  alias Episodical.External.Provider.TheTVDB
  alias Episodical.Model.Episodic

  @doc """
  The EpisodicalUpdate worker refreshes a full Episodic: it loads the metadata
  and episodes from the provider, then scans the Episodic's Path (when it has
  one) for files to match against those episodes. Both outcomes are recorded in
  the audit log.

  Returns the updated Episodic and the number of files matched to episodes.
  """
  @spec perform(map) :: {:ok, Episodic.t(), non_neg_integer()}
  def perform(input) do
    episodic =
      Model.get_episodic!(input["id"])
      |> Repo.preload([:provider, :path])

    provider =
      External.get_provider!(episodic.provider_id)
      |> Repo.preload([:token])

    provider_id = provider.id

    result =
      provider
      |> query_provider(:main_episodic, episodic)
      |> update_episodic
      |> capture_genres(provider_id)
      |> capture_episodes(provider_id)
      |> store_full_episodic(episodic)

    case result do
      {:ok, episodic} ->
        record(episodic.id, "update_episodic", true, "Metadata refreshed from #{provider.name}.")
        scan_files(episodic)

      {:error, reason} ->
        raise "Unable to update episodic #{episodic.id}: #{inspect(reason)}"
    end
  end

  # Without a Path there is nothing to scan. A failed scan doesn't fail the
  # job, since the metadata has already been stored; it's recorded instead.
  defp scan_files(%Episodic{path: nil} = episodic), do: {:ok, episodic, 0}

  defp scan_files(episodic) do
    case episodic |> Repo.preload([:episodes]) |> Episodical.Local.discover_files() do
      {:ok, count} ->
        files = if count == 1, do: "1 file", else: "#{count} files"
        message = "#{files} matched to episodes in #{episodic.path.name}."
        record(episodic.id, "scan_files", true, message)
        {:ok, episodic, count}

      {:error, reason} ->
        Logger.warning("File discovery failed for episodic #{episodic.id}: #{reason}")
        record(episodic.id, "scan_files", false, reason)
        {:ok, episodic, 0}
    end
  end

  @doc false
  def on_failure(arguments, error) do
    Logger.error("Episodical update job failed (#{inspect(arguments)}): #{inspect(error)}")

    with %{"id" => episodic_id} <- arguments do
      record(episodic_id, "update_episodic", false, inspect(error))
    end
  end

  defp record(episodic_id, action, success?, debug) do
    Audit.create_log(%{
      action_taken: action,
      entity_id: episodic_id,
      entity_type: "episodic",
      was_success: success?,
      debug: debug
    })
  rescue
    record_error ->
      Logger.error("Could not record #{action} audit log: #{inspect(record_error)}")
  end

  defp query_provider(%{service_type: "thetvdb"} = provider, type, episodic) do
    case type do
      :main_episodic ->
        TheTVDB.get_series(provider, episodic.external_id, Model.metadata_language())

      :episodic_episodes ->
        {:ok, ""}

      _ ->
        {:error, {:unsupported_query_type, type}}
    end
  end

  # Providers we don't know how to query yet are reported as a graceful
  # error rather than crashing the job with a FunctionClauseError.
  defp query_provider(provider, _type, _episodic) do
    {:error, {:unsupported_provider, provider.service_type}}
  end

  defp update_episodic({:error}), do: {:error, :request_failed}

  defp update_episodic({:error, reason}), do: {:error, reason}

  defp update_episodic(
         {:ok,
          %{
            "data" => %{
              "remoteIds" => remotes,
              "image" => image,
              "status" => %{
                "name" => status
              },
              "nextAired" => next_airing,
              "overview" => overview,
              "originalLanguage" => original_language
            }
          } = results}
       ) do
    # Not every series is listed on IMDB, so this may be nil.
    imdb_id = Enum.find_value(remotes, fn x -> x["sourceName"] == "IMDB" && x["id"] end)

    date =
      case Date.from_iso8601(next_airing) do
        {:ok, date} ->
          DateTime.new!(date, ~T[00:00:00])

        _ ->
          nil
      end

    {:ok,
     %{
       :image => image,
       :status => status,
       :last_checked_at => DateTime.now!("Etc/UTC"),
       :overview => overview,
       :original_language => original_language,
       :next_airing => date,
       :imdb_id => imdb_id
     }, results}
  end

  defp capture_genres({:error, reason}, _provider_id), do: {:error, reason}

  defp capture_genres(
         {:ok, change, %{"data" => %{"id" => series_id, "genres" => genres}} = results},
         provider_id
       ) do
    genre_changes =
      Enum.map(genres, fn v ->
        %{
          :external_id => "#{Integer.to_string(series_id)}.#{Integer.to_string(v["id"])}",
          :genre => v["name"],
          :provider_id => provider_id
        }
      end)

    {:ok, Map.put_new(change, :genres, genre_changes), results}
  end

  defp capture_episodes({:error, reason}, _provider_id), do: {:error, reason}

  defp capture_episodes(
         {:ok, change, %{"data" => %{"id" => series_id, "episodes" => episodes}} = results},
         provider_id
       ) do
    episode_changes =
      Enum.map(episodes, fn v ->
        released_at =
          try do
            case Date.from_iso8601(v["aired"]) do
              {:ok, released} ->
                DateTime.new!(released, ~T[00:00:00])

              _ ->
                nil
            end
          rescue
            FunctionClauseError -> nil
          end

        %{
          :provider_id => provider_id,
          :external_id => "#{Integer.to_string(series_id)}.#{Integer.to_string(v["id"])}",
          :title => v["name"],
          :season => v["seasonNumber"],
          :released_at => released_at,
          :is_watched => false,
          :watched_at => nil,
          :overview => v["overview"],
          :index => v["number"]
        }
      end)

    {:ok, Map.put_new(change, :episodes, episode_changes), results}
  end

  defp store_full_episodic({:error, reason}, _episodic), do: {:error, reason}

  defp store_full_episodic({:ok, change, _}, episodic) do
    Episodic.full_changeset(episodic, change)
    |> Repo.update()
  end
end
