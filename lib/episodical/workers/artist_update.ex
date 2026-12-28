defmodule Episodical.Workers.ArtistUpdate do
  use Que.Worker

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Episodical.Audit
  alias Episodical.External.Provider.MusicBrainz
  alias Episodical.Local
  alias Episodical.Model
  alias Episodical.Model.Artist
  alias Episodical.Model.Artist.Album
  alias Episodical.Repo

  @doc """
  The ArtistUpdate worker refreshes an Artist: it loads the Artist's albums
  and their songs from its provider and stores them, then scans the Artist's
  Path (when it has one) for files to match against those songs. Both
  outcomes are recorded in the audit log.

  Returns the updated Artist and the number of files matched to songs.
  """
  @spec perform(map) :: {:ok, Artist.t(), non_neg_integer()}
  def perform(%{"id" => id}) do
    artist = id |> Model.get_artist!() |> Repo.preload([:provider, :path])

    result =
      with {:ok, data} <- query_provider(artist.provider, artist) do
        Model.store_artist_discography(artist, data)
      end

    case result do
      {:ok, artist} ->
        record(
          artist.id,
          "update_artist",
          true,
          "Discography refreshed from #{artist.provider.name}."
        )

        scan_files(artist)

      {:error, reason} ->
        raise "Unable to update artist #{artist.id}: #{inspect(reason)}"
    end
  end

  # Without a Path there is nothing to scan. A failed scan doesn't fail the
  # job, since the discography has already been stored; it's recorded instead.
  defp scan_files(%Artist{path: nil} = artist), do: {:ok, artist, 0}

  defp scan_files(artist) do
    albums = from(a in Album, where: a.is_included, preload: :songs)

    case artist |> Repo.preload([albums: albums], force: true) |> Local.discover_artist_files() do
      {:ok, count} ->
        files = if count == 1, do: "1 file", else: "#{count} files"
        record(artist.id, "scan_files", true, "#{files} matched to songs in #{artist.path.name}.")
        {:ok, artist, count}

      {:error, reason} ->
        Logger.warning("File discovery failed for artist #{artist.id}: #{reason}")
        record(artist.id, "scan_files", false, reason)
        {:ok, artist, 0}
    end
  end

  defp query_provider(nil, _artist), do: {:error, :no_provider}

  # Songs are only loaded for the included albums: studio albums and EPs
  # unless left out, and any other album once it's included.
  defp query_provider(%{service_type: "musicbrainz"} = provider, artist) do
    with {:ok, data} <- MusicBrainz.get_artist(provider, artist.external_id) do
      included = Model.artist_album_inclusion(artist)

      albums =
        Enum.map(data["albums"], fn album ->
          with true <- Map.get(included, album["id"], album["default_included"]),
               {:ok, songs} <- MusicBrainz.get_album_songs(provider, album["id"]) do
            Map.put(album, "songs", songs)
          else
            _ -> album
          end
        end)

      {:ok, %{data | "albums" => albums}}
    end
  end

  defp query_provider(provider, _artist),
    do: {:error, {:unsupported_provider, provider.service_type}}

  @doc false
  def on_failure(arguments, error) do
    Logger.error("Artist update job failed (#{inspect(arguments)}): #{inspect(error)}")

    with %{"id" => artist_id} <- arguments do
      record(artist_id, "update_artist", false, inspect(error))
    end
  end

  defp record(artist_id, action, success?, debug) do
    Audit.create_log(%{
      action_taken: action,
      entity_id: artist_id,
      entity_type: "artist",
      was_success: success?,
      debug: debug
    })
  rescue
    record_error ->
      Logger.error("Could not record #{action} audit log: #{inspect(record_error)}")
  end
end
