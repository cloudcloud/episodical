defmodule EpisodicalWeb.ArtistController do
  use EpisodicalWeb, :controller

  alias Episodical.Local
  alias Episodical.Model
  alias Episodical.Model.Artist
  alias Episodical.Repo

  def index(conn, _params) do
    artists = Model.list_artists()
    render(conn, :index, artists: artists)
  end

  def new(conn, params) do
    paths = Local.list_paths()

    # The Path can be prefilled. Otherwise, when there's only one Path, choose
    # it by default.
    changeset = Model.change_artist(%Artist{path_id: params["path_id"] || only_id(paths)})
    render(conn, :new, changeset: changeset, paths: options(paths))
  end

  def create(conn, %{"artist" => artist_params}) do
    case Model.create_artist(artist_params) do
      {:ok, artist} ->
        conn
        |> put_flash(:info, "Artist created successfully.")
        |> redirect(to: ~p"/artists/#{artist}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :new, changeset: changeset, paths: list_paths())
    end
  end

  def show(conn, %{"id" => id}) do
    artist = Model.get_artist!(id) |> Repo.preload(:path)
    render(conn, :show, artist: artist)
  end

  def edit(conn, %{"id" => id}) do
    artist = Model.get_artist!(id)
    changeset = Model.change_artist(artist)
    render(conn, :edit, artist: artist, changeset: changeset, paths: list_paths())
  end

  def update(conn, %{"id" => id, "artist" => artist_params}) do
    artist = Model.get_artist!(id)

    case Model.update_artist(artist, artist_params) do
      {:ok, artist} ->
        conn
        |> put_flash(:info, "Artist updated successfully.")
        |> redirect(to: ~p"/artists/#{artist}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :edit, artist: artist, changeset: changeset, paths: list_paths())
    end
  end

  def delete(conn, %{"id" => id}) do
    artist = Model.get_artist!(id)
    {:ok, _artist} = Model.delete_artist(artist)

    conn
    |> put_flash(:info, "Artist deleted successfully.")
    |> redirect(to: ~p"/artists")
  end

  defp list_paths, do: options(Local.list_paths())

  defp options(records), do: Enum.map(records, &{&1.name, &1.id})

  defp only_id([%{id: id}]), do: id
  defp only_id(_records), do: nil
end
