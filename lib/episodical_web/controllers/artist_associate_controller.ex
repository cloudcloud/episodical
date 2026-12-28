defmodule EpisodicalWeb.ArtistAssociateController do
  use EpisodicalWeb, :controller

  alias Episodical.Model
  alias Episodical.External

  # Searches by the artist's name and formed year unless a different search
  # was entered on the page; a blank year searches every year.
  def show(conn, %{"id" => id, "artist_id" => artist_id} = params) do
    artist = Model.get_artist!(artist_id)
    provider = External.get_provider!(id)

    query = search_param(params, "query", artist.name)
    year = params |> search_param("year", to_string(artist.formed_year)) |> parse_year()

    case External.search_artist_matches(provider, query, year) do
      {:ok, results} ->
        render(conn, :show,
          artist: artist,
          provider: provider,
          results: results,
          query: query,
          year: year,
          changeset: Model.change_artist(artist)
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> redirect(to: ~p"/artists/#{artist}")
    end
  end

  def create(
        conn,
        %{"artist_id" => id, "external_id" => external_id, "provider_id" => provider_id} = params
      ) do
    artist = Model.get_artist!(id)
    provider = External.get_provider!(provider_id)

    with {:ok, external_id, message} <- check_artist(provider, external_id, params["manual"]),
         {:ok, artist} <- Model.associate_artist_provider(artist, provider, external_id) do
      conn
      |> put_flash(:info, message)
      |> redirect(to: ~p"/artists/#{artist}")
    else
      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Unable to associate the provider with this artist.")
        |> redirect(to: ~p"/artists/#{artist}")

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> redirect(to: ~p"/artists/#{artist}/associate/#{provider}")
    end
  end

  # An artist picked from the search results is known to exist; one entered
  # by hand is checked with the provider first.
  defp check_artist(provider, external_id, "true") do
    with {:ok, external_id, name} <- External.find_artist(provider, external_id) do
      {:ok, external_id, "Linked to \"#{name}\" on #{provider.name}. Its albums are loading."}
    end
  end

  defp check_artist(_provider, external_id, _manual),
    do: {:ok, external_id, "Artist provider updated successfully. Its albums are loading."}

  defp search_param(params, key, default) do
    case params do
      %{^key => value} when is_binary(value) -> String.trim(value)
      _ -> default
    end
  end

  defp parse_year(value) do
    case Integer.parse(value) do
      {year, ""} -> year
      _ -> nil
    end
  end
end
