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

      assert {:ok, ep, files_found} = EpisodicalUpdate.perform(input)
      assert ep.id == episodic.id
      assert files_found == []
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

      assert {:ok, ep, files_found} = EpisodicalUpdate.perform(%{"id" => episodic.id})
      assert ep.id == episodic.id
      assert files_found == []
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
