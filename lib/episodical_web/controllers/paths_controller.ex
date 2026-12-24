defmodule EpisodicalWeb.PathsController do
  use EpisodicalWeb, :controller

  alias Episodical.Local
  alias Episodical.Local.Path

  def index(conn, _params) do
    paths = Local.list_paths()
    render(conn, :index, paths: paths, options: [])
  end

  def new(conn, _params) do
    changeset = Local.change_path(%Path{})
    render(conn, :new, changeset: changeset)
  end

  def create(conn, %{"path" => path_params}) do
    case Local.create_path(path_params) do
      {:ok, path} ->
        conn
        |> put_flash(:info, "Path created successfully.")
        |> redirect(to: ~p"/paths/#{path}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :new, changeset: changeset)
    end
  end

  def show(conn, %{"id" => id}) do
    path =
      Local.get_path!(id)
      |> Episodical.Repo.preload(:episodics)

    render(conn, :show, path: path, folders: Local.list_path_folders(path))
  end

  def edit(conn, %{"id" => id}) do
    path = Local.get_path!(id)
    changeset = Local.change_path(path)

    render(conn, :edit, path: path, changeset: changeset)
  end

  def update(conn, %{"id" => id, "path" => path_params}) do
    path = Local.get_path!(id)

    case Local.update_path(path, path_params) do
      {:ok, path} ->
        conn
        |> put_flash(:info, "Path updated successfully.")
        |> redirect(to: ~p"/paths/#{path}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :edit, path: path, changeset: changeset)
    end
  end

  def check(conn, %{"paths_id" => id}) do
    Local.enqueue_path_check(id)

    conn
    |> put_flash(
      :info,
      "Check started. Folders will update shortly; results appear on the Audit page."
    )
    |> redirect(to: ~p"/paths/#{id}")
  end

  def ignore_folder(conn, %{"paths_id" => id, "folder_id" => folder_id}) do
    set_ignored(conn, id, folder_id, true, "Ignoring")
  end

  def unignore_folder(conn, %{"paths_id" => id, "folder_id" => folder_id}) do
    set_ignored(conn, id, folder_id, false, "Showing again:")
  end

  defp set_ignored(conn, id, folder_id, ignored?, message) do
    {:ok, folder} =
      id |> Local.get_path_folder!(folder_id) |> Local.set_path_folder_ignored(ignored?)

    conn
    |> put_flash(:info, "#{message} #{folder.name}.")
    |> redirect(to: ~p"/paths/#{id}")
  end

  def delete(conn, %{"id" => id}) do
    path = Local.get_path!(id)
    {:ok, _} = Local.delete_path(path)

    conn
    |> put_flash(:info, "Path deleted successfully.")
    |> redirect(to: ~p"/paths")
  end
end
