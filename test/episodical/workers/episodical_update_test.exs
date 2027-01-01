defmodule Episodical.Workers.EpisodicalUpdateTest do
  use Episodical.DataCase

  alias Episodical.Repo
  alias Episodical.Model.Config
  alias Episodical.Workers.EpisodicalUpdate

  import Episodical.ExternalFixtures
  import Episodical.LocalFixtures
  import Episodical.ModelFixtures

  @moduletag :capture_log

  describe "the happy path" do
    setup [:setup_data]

    test "will retrieve some data and store it associated", %{
      episodic: episodic
    } do
      input = %{"id" => episodic.id}

      assert {:ok, ep, 0} = EpisodicalUpdate.perform(input)
      assert ep.id == episodic.id

      # No Path is set, so only the metadata refresh is recorded
      assert [%Episodical.Audit.Log{action_taken: "update_episodic", was_success: true}] =
               logs_for(episodic)
    end

    test "scans the Path after refreshing and records the result", %{episodic: episodic} do
      # Start from one copy of each config (the seeds and setup_data both add them)
      Repo.delete_all(Config)
      config_fixture(:episodic_path_layout)
      config_fixture(:episodic_video_extensions)

      config_fixture(:episodic_filename_pattern, %{
        value: ".+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)"
      })

      path = path_fixture(%{name: "test/test_data/"})
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      # The episodic's title has no folder in the test data, so nothing matches
      assert {:ok, _ep, 0} = EpisodicalUpdate.perform(%{"id" => episodic.id})

      logs = Map.new(logs_for(episodic), &{&1.action_taken, &1})
      assert %{was_success: true} = logs["update_episodic"]

      assert %{was_success: true, debug: "0 files matched to episodes in test/test_data/."} =
               logs["scan_files"]
    end
  end

  describe "with a metadata language configured" do
    test "stores the translated overview and episode titles, keeping watched state" do
      Repo.delete_all(Config)
      Repo.insert!(%Config{name: "episodical_language", value: "jpn", is_active: true})

      token = token_fixture()
      episodic = episodic_fixture(provider_id: token.provider_id, external_id: "777")

      # An episode that's already stored and watched (external_id isn't castable)
      episode_fixture(%{title: "Old title", is_watched: true, episodic_id: episodic.id})
      |> Ecto.Changeset.change(external_id: "777.1")
      |> Repo.update!()

      api = "https://api4.thetvdb.com/v4/series/777"

      stub_get("#{api}/extended?meta=episodes&short=true", %{
        status: "success",
        data: %{
          id: 777,
          remoteIds: [%{sourceName: "IMDB", id: "tt777"}],
          image: "https://example.com/777.png",
          status: %{name: "continuing"},
          nextAired: "",
          overview: "Original overview",
          originalLanguage: "eng",
          overviewTranslations: ["eng", "jpn"],
          genres: [],
          episodes: [
            %{
              id: 1,
              name: "Pilot",
              overview: "First",
              seasonNumber: 1,
              number: 1,
              aired: "2020-01-01"
            },
            %{
              id: 2,
              name: "Second",
              overview: "Next",
              seasonNumber: 1,
              number: 2,
              aired: "2020-01-08"
            }
          ]
        }
      })

      stub_get("#{api}/translations/jpn", %{
        status: "success",
        data: %{language: "jpn", overview: "日本語の概要"}
      })

      stub_get("#{api}/episodes/default/jpn?page=0", %{
        status: "success",
        data: %{episodes: [%{id: 1, name: "パイロット", overview: "最初"}]},
        links: %{next: nil}
      })

      assert {:ok, _episodic, 0} = EpisodicalUpdate.perform(%{"id" => episodic.id})

      episodic = Episodical.Model.get_episodic!(episodic.id) |> Repo.preload(:episodes)
      assert episodic.overview == "日本語の概要"

      episodes = Map.new(episodic.episodes, &{&1.external_id, &1})

      assert %{title: "パイロット", overview: "最初", is_watched: true} = episodes["777.1"]
      assert %{title: "Second", overview: "Next"} = episodes["777.2"]
    end
  end

  describe "when the series has no IMDB ID" do
    test "stores the metadata with no IMDB ID" do
      token = token_fixture()
      episodic = episodic_fixture(provider_id: token.provider_id, external_id: "365490")

      stub_get("https://api4.thetvdb.com/v4/series/365490/extended?meta=episodes&short=true", %{
        status: "success",
        data: %{
          id: 365_490,
          remoteIds: [%{sourceName: "TheMovieDB.com", id: "80864"}],
          image: "https://example.com/365490.png",
          status: %{name: "Ended"},
          nextAired: "",
          overview: "Comedy factual series",
          originalLanguage: "eng",
          genres: [],
          episodes: []
        }
      })

      assert {:ok, _episodic, 0} = EpisodicalUpdate.perform(%{"id" => episodic.id})

      episodic = Episodical.Model.get_episodic!(episodic.id)
      assert episodic.imdb_id == nil
      assert episodic.overview == "Comedy factual series"
    end
  end

  describe "with an unsupported provider" do
    test "raises a descriptive error instead of crashing opaquely" do
      provider = provider_fixture(service_type: "otherservice")
      episodic = episodic_fixture(provider_id: provider.id)

      assert_raise RuntimeError, ~r/Unable to update episodic/, fn ->
        EpisodicalUpdate.perform(%{"id" => episodic.id})
      end
    end
  end

  describe "when the provider request fails" do
    test "raises a descriptive error instead of crashing opaquely" do
      token = token_fixture() |> Repo.preload([:provider])
      episodic = episodic_fixture(provider_id: token.provider.id)

      RequestStub.set_response(
        :get,
        "https://api4.thetvdb.com/v4/series/#{episodic.external_id}/extended?meta=episodes&short=true",
        {:error, :timeout}
      )

      assert_raise RuntimeError, ~r/Unable to update episodic/, fn ->
        EpisodicalUpdate.perform(%{"id" => episodic.id})
      end
    end
  end

  describe "when file discovery fails" do
    setup [:setup_data]

    test "completes the job with no files instead of crashing opaquely", %{episodic: episodic} do
      path = path_fixture(%{name: "test/does_not_exist/"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      assert {:ok, ep, 0} = EpisodicalUpdate.perform(%{"id" => episodic.id})
      assert ep.id == episodic.id

      assert [%Episodical.Audit.Log{was_success: false, debug: debug}] =
               Enum.filter(logs_for(episodic), &(&1.action_taken == "scan_files"))

      assert debug =~ "Path is not a valid location."
    end
  end

  describe "on_failure/2" do
    test "records the failure in the audit log" do
      episodic = episodic_fixture()
      error = %RuntimeError{message: "Unable to update episodic #{episodic.id}: :timeout"}

      EpisodicalUpdate.on_failure(%{"id" => episodic.id}, error)

      assert [%Episodical.Audit.Log{} = log] = Episodical.Audit.list_logs()
      assert log.action_taken == "update_episodic"
      assert log.entity_id == episodic.id
      assert log.entity_type == "episodic"
      assert log.was_success == false
      assert log.debug =~ ":timeout"
    end
  end

  defp logs_for(episodic),
    do: Enum.filter(Episodical.Audit.list_logs(), &(&1.entity_id == episodic.id))

  defp stub_get(url, body) do
    RequestStub.set_response(
      :get,
      url,
      {:ok, %{status_code: 200, body: Jason.encode!(body)}}
    )
  end

  defp setup_data(_) do
    token = token_fixture() |> Repo.preload([:provider])
    episodic = episodic_fixture(provider_id: token.provider.id) |> Repo.preload([:provider])

    config = [
      %{
        name: "episodical_language",
        value: "eng",
        is_active: true
      },
      %{
        name: "episodic_filename_pattern",
        value: ".+\\.S(\\d+)E(\\d+)\\.([a-z0-9]+)",
        is_active: true
      },
      %{
        name: "episodic_path_layout",
        value: ":upper_word_title/:upper_word_season/:files",
        is_active: true
      }
    ]

    config
    |> Enum.each(fn data ->
      Repo.insert!(%Config{
        name: data[:name],
        value: data[:value],
        is_active: data[:is_active]
      })
    end)

    RequestStub.set_response(
      :get,
      "https://api4.thetvdb.com/v4/series/#{episodic.external_id}/extended?meta=episodes&short=true",
      {:ok,
       %{
         status_code: 200,
         body:
           %{
             status: "success",
             data: %{
               id: episodic.external_id,
               remoteIds: [
                 %{
                   sourceName: "IMDB",
                   id: "tt666"
                 }
               ],
               image: "https://example.com/img.png",
               status: %{
                 name: "continuing"
               },
               nextAired: "2025-07-19",
               overview: "This is the overview",
               originalLanguage: "eng",
               genres: [
                 #
               ],
               episodes: [
                 #
               ]
             }
           }
           |> Jason.encode!()
       }}
    )

    %{episodic: episodic, provider: token.provider}
  end
end
