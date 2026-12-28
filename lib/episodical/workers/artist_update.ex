defmodule Episodical.Workers.ArtistUpdate do
  use Que.Worker

  require Logger

  alias Episodical.Audit
  alias Episodical.External.Provider.MusicBrainz
  alias Episodical.Model
  alias Episodical.Model.Artist
  alias Episodical.Repo

  @doc """
  The ArtistUpdate worker refreshes an Artist: it loads the Artist's albums
  and their songs from its provider and stores them, recording the outcome in
  the audit log.

  Returns the updated Artist.
  """
  @spec perform(map) :: {:ok, Artist.t()}
  def perform(%{"id" => id}) do
    artist = id |> Model.get_artist!() |> Repo.preload(:provider)

    result =
      with {:ok, data} <- query_provider(artist.provider, artist) do
        Model.store_artist_discography(artist, data)
      end

    case result do
      {:ok, artist} ->
        record(artist.id, true, "Discography refreshed from #{artist.provider.name}.")
        {:ok, artist}

      {:error, reason} ->
        raise "Unable to update artist #{artist.id}: #{inspect(reason)}"
    end
  end

  defp query_provider(nil, _artist), do: {:error, :no_provider}

  defp query_provider(%{service_type: "musicbrainz"} = provider, artist),
    do: MusicBrainz.get_artist(provider, artist.external_id)

  defp query_provider(provider, _artist),
    do: {:error, {:unsupported_provider, provider.service_type}}

  @doc false
  def on_failure(arguments, error) do
    Logger.error("Artist update job failed (#{inspect(arguments)}): #{inspect(error)}")

    with %{"id" => artist_id} <- arguments do
      record(artist_id, false, inspect(error))
    end
  end

  defp record(artist_id, success?, debug) do
    Audit.create_log(%{
      action_taken: "update_artist",
      entity_id: artist_id,
      entity_type: "artist",
      was_success: success?,
      debug: debug
    })
  rescue
    record_error ->
      Logger.error("Could not record update_artist audit log: #{inspect(record_error)}")
  end
end
