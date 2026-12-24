defmodule EpisodicalWeb.EpisodicController do
  use EpisodicalWeb, :controller

  import Ecto.Query, only: [from: 2]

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

  def new(conn, params) do
    paths = Local.list_paths()
    providers = External.list_providers_by_type("episodic")

    # The title and Path can be prefilled, such as from a folder found on a
    # Path's page. Otherwise, when there's only one Path or Provider, choose it
    # by default.
    changeset =
      Model.change_episodic(%Episodic{
        title: params["title"],
        path_id: params["path_id"] || only_id(paths)
      })

    render(conn, :new,
      changeset: changeset,
      paths: options(paths),
      providers: options(providers),
      provider_id: only_id(providers)
    )
  end

  def create(conn, %{"episodic" => episodic_params}) do
    # The Provider is only stored once a series on it is matched, below
    {provider_id, episodic_params} = Map.pop(episodic_params, "provider_id")

    case Model.create_episodic(episodic_params) do
      {:ok, episodic} ->
        match_provider(conn, episodic, find_episodic_provider(provider_id))

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :new,
          changeset: changeset,
          paths: list_paths(),
          providers: options(External.list_providers_by_type("episodic")),
          provider_id: provider_id
        )
    end
  end

  # After creating, match the Episodic to a series on the chosen Provider. A
  # single search result is linked straight away; several go to the selection
  # page; none (or a failed search) leave it to be configured when editing.
  defp match_provider(conn, episodic, nil) do
    conn
    |> put_flash(:info, "Episodic created successfully.")
    |> redirect(to: ~p"/episodics/#{episodic}")
  end

  defp match_provider(conn, episodic, provider) do
    case External.search_episodic_matches(provider, episodic.title, episodic.release_year) do
      {:ok, [match]} ->
        {:ok, episodic} = Model.associate_provider(episodic, provider, match["id"])

        conn
        |> put_flash(
          :info,
          "Episodic created and matched to \"#{match["name"]}\" on #{provider.name}. " <>
            "Its metadata is loading."
        )
        |> redirect(to: ~p"/episodics/#{episodic}")

      {:ok, []} ->
        conn
        |> put_flash(
          :error,
          "Episodic created, but #{provider.name} found no matching series. " <>
            "Try a different search below, or enter the series ID."
        )
        |> redirect(to: ~p"/episodics/#{episodic}/associate/#{provider}")

      {:ok, _matches} ->
        conn
        |> put_flash(:info, "Episodic created. Choose the matching series from #{provider.name}.")
        |> redirect(to: ~p"/episodics/#{episodic}/associate/#{provider}")

      {:error, reason} ->
        conn
        |> put_flash(:error, "Episodic created, but it couldn't be matched: #{reason}")
        |> redirect(to: ~p"/episodics/#{episodic}")
    end
  end

  defp find_episodic_provider(id) when is_binary(id) and id != "" do
    Enum.find(External.list_providers_by_type("episodic"), &(&1.id == id))
  end

  defp find_episodic_provider(_id), do: nil

  def show(conn, %{"id" => id}) do
    episodic =
      Model.get_episodic!(id)
      |> Repo.preload([
        :provider,
        :genres,
        :path,
        :files,
        episodes: [files: from(f in Local.File, order_by: f.name)]
      ])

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
    |> put_flash(
      :info,
      "Refresh started. Metadata and files will update shortly; results appear on the Audit page."
    )
    |> redirect(to: ~p"/episodics/#{id}")
  end

  def watch(conn, %{"episodic_id" => id, "episode_id" => episode_id}) do
    episode = Model.get_episode!(episode_id)

    with true <- episode.episodic_id == id,
         {:ok, episode} <- Model.toggle_episode_watched(episode) do
      message = if episode.is_watched, do: "watched", else: "unwatched"

      conn
      |> put_flash(:info, "Marked episode #{message}.")
      |> redirect(to: ~p"/episodics/#{id}")
    else
      _ ->
        conn
        |> put_flash(:error, "Unable to mark episode watched!")
        |> redirect(to: ~p"/episodics/#{id}")
    end
  end

  # Removes a file's match to its episode. Only the record linking them is
  # deleted; the file stays on disk.
  def unmatch_file(conn, %{"episodic_id" => id, "file_id" => file_id}) do
    file = Local.get_file!(file_id)

    with true <- file.episodic_id == id,
         {:ok, _file} <- Local.delete_file(file) do
      conn
      |> put_flash(:info, "Removed the match for #{Path.basename(file.name)}.")
      |> redirect(to: ~p"/episodics/#{id}")
    else
      _ ->
        conn
        |> put_flash(:error, "Unable to remove the matched file!")
        |> redirect(to: ~p"/episodics/#{id}")
    end
  end

  defp list_paths, do: options(Local.list_paths())

  defp options(records), do: Enum.map(records, &{&1.name, &1.id})

  defp only_id([%{id: id}]), do: id
  defp only_id(_records), do: nil
end
