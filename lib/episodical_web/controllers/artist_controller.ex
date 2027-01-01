defmodule EpisodicalWeb.ArtistController do
  use EpisodicalWeb, :controller

  import Ecto.Query, only: [from: 2]

  alias Episodical.External
  alias Episodical.Local
  alias Episodical.Model
  alias Episodical.Model.Artist
  alias Episodical.Model.Artist.Album
  alias Episodical.Model.Artist.Song
  alias Episodical.Repo
  alias EpisodicalWeb.Sorting

  # The last sort chosen on the index is remembered in the session.
  @sort_session_key "artists_sort"

  def index(conn, %{"reset_sort" => _}) do
    conn
    |> delete_session(@sort_session_key)
    |> redirect(to: ~p"/artists")
  end

  def index(conn, params) do
    {sort_params, conn} =
      if Map.has_key?(params, "order_by") do
        sort_params = Map.take(params, ["order_by", "order_directions"])
        {sort_params, put_session(conn, @sort_session_key, sort_params)}
      else
        {get_session(conn, @sort_session_key) || %{}, conn}
      end

    {artists, flop} = Model.list_artists_sorted(sort_params)

    sorting =
      Sorting.from_flop(flop, Artist.sortable_fields(), fn params ->
        ~p"/artists?#{params}"
      end)

    render(conn, :index, artists: artists, sorting: sorting)
  end

  def new(conn, params) do
    paths = Local.list_paths()
    providers = External.list_providers_by_type("artist")

    # The Path can be prefilled. Otherwise, when there's only one Path or
    # Provider, choose it by default.
    changeset = Model.change_artist(%Artist{path_id: params["path_id"] || only_id(paths)})

    render(conn, :new,
      changeset: changeset,
      paths: options(paths),
      providers: options(providers),
      provider_id: only_id(providers)
    )
  end

  def create(conn, %{"artist" => artist_params}) do
    # The Provider is only stored once an artist on it is matched, below
    {provider_id, artist_params} = Map.pop(artist_params, "provider_id")

    case Model.create_artist(artist_params) do
      {:ok, artist} ->
        match_provider(conn, artist, find_artist_provider(provider_id))

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :new,
          changeset: changeset,
          paths: list_paths(),
          providers: options(External.list_providers_by_type("artist")),
          provider_id: provider_id
        )
    end
  end

  # After creating, match the Artist to an artist on the chosen Provider. A
  # single search result is linked straight away; several go to the selection
  # page; none (or a failed search) leave it to be configured when editing.
  defp match_provider(conn, artist, nil) do
    conn
    |> put_flash(:info, "Artist created successfully.")
    |> redirect(to: ~p"/artists/#{artist}")
  end

  defp match_provider(conn, artist, provider) do
    case External.search_artist_matches(provider, artist.name, artist.formed_year) do
      {:ok, [match]} ->
        {:ok, artist} = Model.associate_artist_provider(artist, provider, match["id"])

        conn
        |> put_flash(
          :info,
          "Artist created and matched to \"#{match["name"]}\" on #{provider.name}. " <>
            "Its albums are loading."
        )
        |> redirect(to: ~p"/artists/#{artist}")

      {:ok, []} ->
        conn
        |> put_flash(
          :error,
          "Artist created, but #{provider.name} found no matching artist. " <>
            "Try a different search below, or enter the artist ID."
        )
        |> redirect(to: ~p"/artists/#{artist}/associate/#{provider}")

      {:ok, _matches} ->
        conn
        |> put_flash(:info, "Artist created. Choose the matching artist from #{provider.name}.")
        |> redirect(to: ~p"/artists/#{artist}/associate/#{provider}")

      {:error, reason} ->
        conn
        |> put_flash(:error, "Artist created, but it couldn't be matched: #{reason}")
        |> redirect(to: ~p"/artists/#{artist}")
    end
  end

  defp find_artist_provider(id) when is_binary(id) and id != "" do
    Enum.find(External.list_providers_by_type("artist"), &(&1.id == id))
  end

  defp find_artist_provider(_id), do: nil

  def show(conn, %{"id" => id}) do
    albums =
      from(a in Album,
        order_by: [asc_nulls_last: a.released_at, asc: a.title],
        preload: [
          songs:
            ^from(s in Song,
              order_by: s.track_index,
              preload: [files: ^from(f in Local.File, order_by: f.name)]
            )
        ]
      )

    artist = Model.get_artist!(id) |> Repo.preload([:path, :provider, albums: albums])
    render(conn, :show, artist: artist)
  end

  def edit(conn, %{"id" => id}) do
    artist = Model.get_artist!(id)
    changeset = Model.change_artist(artist)

    render(conn, :edit,
      artist: artist,
      changeset: changeset,
      paths: list_paths(),
      providers: External.list_providers_by_type("artist")
    )
  end

  def update(conn, %{"id" => id, "artist" => artist_params}) do
    artist = Model.get_artist!(id)

    case Model.update_artist(artist, artist_params) do
      {:ok, artist} ->
        conn
        |> put_flash(:info, "Artist updated successfully.")
        |> redirect(to: ~p"/artists/#{artist}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :edit,
          artist: artist,
          changeset: changeset,
          paths: list_paths(),
          providers: External.list_providers_by_type("artist")
        )
    end
  end

  def delete(conn, %{"id" => id}) do
    artist = Model.get_artist!(id)
    {:ok, _artist} = Model.delete_artist(artist)

    conn
    |> put_flash(:info, "Artist deleted successfully.")
    |> redirect(to: ~p"/artists")
  end

  def refresh(conn, %{"artist_id" => id}) do
    Model.enqueue_artist_update(id)

    conn
    |> put_flash(
      :info,
      "Refresh started. Albums and files will update shortly; results appear on the Audit page."
    )
    |> redirect(to: ~p"/artists/#{id}")
  end

  def include_album(conn, %{"artist_id" => id, "album_id" => album_id}) do
    {:ok, album} = id |> Model.get_artist_album!(album_id) |> Model.set_album_included(true)
    Model.enqueue_artist_update(id)

    conn
    |> put_flash(:info, "Including #{album.title}. Its songs and files are loading.")
    |> redirect(to: ~p"/artists/#{id}")
  end

  def exclude_album(conn, %{"artist_id" => id, "album_id" => album_id}) do
    {:ok, album} = id |> Model.get_artist_album!(album_id) |> Model.set_album_included(false)

    conn
    |> put_flash(:info, "Moved #{album.title} back to the additional albums.")
    |> redirect(to: ~p"/artists/#{id}")
  end

  defp list_paths, do: options(Local.list_paths())

  defp options(records), do: Enum.map(records, &{&1.name, &1.id})

  defp only_id([%{id: id}]), do: id
  defp only_id(_records), do: nil
end
