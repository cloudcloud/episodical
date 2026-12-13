defmodule EpisodicalWeb.EpisodicController do
  use EpisodicalWeb, :controller

  alias Episodical.External
  alias Episodical.Model
  alias Episodical.Model.Episodic
  alias Episodical.Repo
  alias Episodical.Local
  alias EpisodicalWeb.Sorting

  # The last sort chosen on the index is remembered in the session.
  @sort_session_key "episodics_sort"

  def index(conn, %{"reset_sort" => _}) do
    conn
    |> delete_session(@sort_session_key)
    |> redirect(to: ~p"/episodics")
  end

  def index(conn, params) do
    {sort_params, conn} =
      if Map.has_key?(params, "order_by") do
        sort_params = Map.take(params, ["order_by", "order_directions"])
        {sort_params, put_session(conn, @sort_session_key, sort_params)}
      else
        {get_session(conn, @sort_session_key) || %{}, conn}
      end

    {episodics, flop} = Model.list_episodics_sorted(sort_params)

    sorting =
      Sorting.from_flop(flop, Episodic.sortable_fields(), fn params ->
        ~p"/episodics?#{params}"
      end)

    render(conn, :index, episodics: episodics, sorting: sorting)
  end

  def new(conn, _params) do
    changeset = Model.change_episodic(%Episodic{} |> Repo.preload(:path))
    render(conn, :new, paths: list_paths(), changeset: changeset)
  end

  def create(conn, %{"episodic" => episodic_params}) do
    case Model.create_episodic(episodic_params) do
      {:ok, episodic} ->
        conn
        |> put_flash(:info, "Episodic created successfully.")
        |> redirect(to: ~p"/episodics/#{episodic}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :new, changeset: changeset, paths: list_paths())
    end
  end

  def show(conn, %{"id" => id}) do
    episodic =
      Model.get_episodic!(id)
      |> Repo.preload([:provider, :genres, :path, :files, episodes: [:file]])

    presenter = %Episodical.Presenters.Episodic{episodic: episodic, seasons: %{}, genres: %{}}
    render(conn, :show, episodic: Episodical.Presenters.Episodic.present(presenter))
  end

  def edit(conn, %{"id" => id}) do
    episodic =
      Model.get_episodic!(id)
      |> Repo.preload(:path)

    changeset = Model.change_episodic(episodic)

    render(conn, :edit,
      episodic: episodic,
      providers: External.list_providers_by_type("episodic"),
      paths: list_paths(),
      changeset: changeset
    )
  end

  def update(conn, %{"id" => id, "episodic" => episodic_params}) do
    episodic = Model.get_episodic!(id)

    case Model.update_episodic(episodic, episodic_params) do
      {:ok, episodic} ->
        conn
        |> put_flash(:info, "Episodic updated successfully.")
        |> redirect(to: ~p"/episodics/#{episodic}")

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :edit,
          episodic: episodic,
          providers: External.list_providers_by_type("episodic"),
          paths: list_paths(),
          changeset: changeset
        )
    end
  end

  def delete(conn, %{"id" => id}) do
    episodic = Model.get_episodic!(id)
    {:ok, _episodic} = Model.delete_episodic(episodic)

    conn
    |> put_flash(:info, "Episodic deleted successfully.")
    |> redirect(to: ~p"/episodics")
  end

  def refresh(conn, %{"episodic_id" => id}) do
    Model.enqueue_episodic_update(id)

    conn
    |> put_flash(:info, "Content refresh begun.")
    |> redirect(to: ~p"/episodics/#{id}")
  end

  def scan(conn, %{"episodic_id" => id}) do
    episodic =
      Model.get_episodic!(id)
      |> Repo.preload([:path, :episodes])

    conn =
      case Local.discover_files(episodic) do
        {:ok, 1} ->
          put_flash(conn, :info, "File scan complete: 1 file matched to an episode.")

        {:ok, count} ->
          put_flash(conn, :info, "File scan complete: #{count} files matched to episodes.")

        {:error, reason} ->
          put_flash(conn, :error, "File scan failed: #{reason}")
      end

    redirect(conn, to: ~p"/episodics/#{id}")
  end

  def watch(conn, %{"episodic_id" => id, "episode_id" => episode_id}) do
    episode = Model.get_episode!(episode_id)

    if episode.episodic_id != id do
      conn
      |> put_flash(:error, "Unable to mark episode watched!")
      |> redirect(to: ~p"/episodics/#{id}")
    else
      conn
      |> put_flash(:info, "Toggle episode as watched.")
      |> redirect(to: ~p"/episodics/#{id}")
    end
  end

  defp list_paths do
    Local.list_paths()
    |> Enum.map(fn x -> {x.name, x.id} end)
  end
end
