defmodule EpisodicalWeb.EpisodesLive do
  @moduledoc """
  The seasons and episodes on an Episodic's page, embedded in that page with
  live_render. Marking an episode watched or unwatched updates it in place,
  without reloading the page.
  """
  use EpisodicalWeb, :live_view

  import Ecto.Query, only: [from: 2]

  alias Episodical.Local
  alias Episodical.Model
  alias Episodical.Repo

  @impl true
  def mount(_params, %{"episodic_id" => episodic_id}, socket) do
    # It sits inside the Episodic page, which already has the app layout.
    {:ok, socket |> assign(:episodic_id, episodic_id) |> assign_seasons(), layout: false}
  end

  @impl true
  def handle_event("toggle_watched", %{"id" => episode_id}, socket) do
    episode = Model.get_episode!(episode_id)

    # Only this page's episodes can be changed from it.
    if episode.episodic_id == socket.assigns.episodic_id do
      {:ok, _episode} = Model.toggle_episode_watched(episode)
      {:noreply, assign_seasons(socket)}
    else
      {:noreply, socket}
    end
  end

  defp assign_seasons(socket) do
    episodic =
      socket.assigns.episodic_id
      |> Model.get_episodic!()
      |> Repo.preload(episodes: [files: from(f in Local.File, order_by: f.name)])

    presenter = %Episodical.Presenters.Episodic{episodic: episodic, seasons: %{}, genres: %{}}
    assign(socket, :seasons, Episodical.Presenters.Episodic.present(presenter).seasons)
  end
end
