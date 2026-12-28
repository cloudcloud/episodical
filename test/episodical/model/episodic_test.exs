defmodule Episodical.Model.EpisodicTest do
  use Episodical.DataCase

  alias Episodical.Model.Episodic
  alias Episodical.Model.Episodic.Episode
  alias Episodical.Repo

  import Episodical.ExternalFixtures
  import Episodical.ModelFixtures

  @genres_input [
    %{
      external_id: "abc-123",
      genre: "first"
    },
    %{
      external_id: "xyz-456",
      genre: "second"
    },
    %{
      external_id: "sdf-789",
      genre: "third"
    }
  ]
  @episodes_input [
    %{
      external_id: "tt-456",
      title: "episode 1",
      season: 1
    },
    %{
      external_id: "tt-123",
      title: "episode 2",
      season: 1
    }
  ]

  describe "#insert_and_get_all_genres" do
    setup [:setup_data]

    test "retrieves upserted genres from input", %{episodic: episodic} do
      {:ok, result_set} =
        Episodic.full_changeset(episodic, %{
          genres: @genres_input,
          episodes: []
        })
        |> Repo.update()

      assert length(result_set.genres) == 3
    end

    test "doesn't change the times when genres are pre-existing", %{episodic: episodic} do
      _ = episodic
    end
  end

  describe "#insert_and_get_all_episodes" do
    setup [:setup_data]

    test "retrieves upserted episodes from input", %{episodic: episodic} do
      {:ok, result_set} =
        Episodic.full_changeset(episodic, %{
          genres: [],
          episodes: @episodes_input
        })
        |> Repo.update()

      assert length(result_set.episodes) == 2
    end

    test "keeps episodes the provider no longer lists", %{episodic: episodic} do
      {:ok, _} =
        episodic
        |> Episodic.full_changeset(%{genres: [], episodes: @episodes_input})
        |> Repo.update()

      [dropped] = Repo.all(from e in Episode, where: e.external_id == "tt-123")
      {:ok, _} = Episodical.Model.toggle_episode_watched(dropped)

      # The provider now lists only the first episode, retitled. The update
      # worker loads the Episodic fresh, so its stored episodes are preloaded.
      {:ok, _} =
        Repo.get!(Episodic, episodic.id)
        |> Episodic.full_changeset(%{
          genres: [],
          episodes: [%{external_id: "tt-456", title: "Pilot", season: 1}]
        })
        |> Repo.update()

      episodes = Repo.all(from e in Episode, where: e.episodic_id == ^episodic.id)

      assert episodes |> Enum.map(&{&1.external_id, &1.title}) |> Enum.sort() ==
               [{"tt-123", "episode 2"}, {"tt-456", "Pilot"}]

      assert Repo.reload!(dropped).is_watched

      # A provider response with no episodes leaves them all in place
      {:ok, _} =
        Repo.get!(Episodic, episodic.id)
        |> Episodic.full_changeset(%{genres: [], episodes: []})
        |> Repo.update()

      assert Repo.aggregate(from(e in Episode, where: e.episodic_id == ^episodic.id), :count) == 2
    end
  end

  defp setup_data(_) do
    token = token_fixture() |> Repo.preload([:provider])

    episodic =
      episodic_fixture(provider_id: token.provider.id)
      |> Repo.preload([:provider, :episodes, :genres, :path])

    %{episodic: episodic, provider: token.provider}
  end
end
