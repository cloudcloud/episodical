defmodule Episodical.UpdateSchedulerTest do
  use Episodical.DataCase

  import Episodical.ExternalFixtures
  import Episodical.ModelFixtures

  alias Episodical.Repo
  alias Episodical.UpdateScheduler
  alias Episodical.Workers.EpisodicalUpdate

  @moduletag :capture_log

  setup :clear_config

  describe "interval_hours/0" do
    test "defaults to 24 hours when no config row exists" do
      assert UpdateScheduler.interval_hours() == 24
    end

    test "uses the configured interval" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "12"})

      assert UpdateScheduler.interval_hours() == 12
    end

    test "falls back to the default when the configured value is invalid" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "not-a-number"})

      assert UpdateScheduler.interval_hours() == 24
    end

    test "falls back to the default when the configured value is not positive" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "0"})

      assert UpdateScheduler.interval_hours() == 24
    end
  end

  describe "enqueue_pending_updates/0" do
    test "enqueues an update job for each auto-check episodic" do
      token = token_fixture() |> Repo.preload([:provider])
      auto_one = episodic_fixture(provider_id: token.provider.id)
      auto_two = episodic_fixture(provider_id: token.provider.id)
      _manual = episodic_fixture(provider_id: token.provider.id, should_auto_check: false)

      stub_series_response(auto_one.external_id)

      assert UpdateScheduler.enqueue_pending_updates() == 2

      # The enqueued jobs are processed by Que; wait for them to complete so the
      # assertions observe the correct episodes end to end.
      assert eventually(fn ->
               Enum.all?([auto_one, auto_two], fn episodic ->
                 Enum.any?(
                   Que.Persistence.completed(EpisodicalUpdate),
                   &(&1.arguments == %{"id" => episodic.id})
                 )
               end)
             end)
    end

    test "enqueues a check job for each auto-check path" do
      auto = Episodical.LocalFixtures.path_fixture(%{name: "/does/not/exist"})
      _manual = Episodical.LocalFixtures.path_fixture(%{should_auto_check: false})

      assert UpdateScheduler.enqueue_pending_updates() == 1
      assert Episodical.JobHelpers.wait_for_job(Episodical.Workers.PathCheck, %{"id" => auto.id})
    end

    test "enqueues an update job for each linked auto-check artist" do
      provider =
        provider_fixture(%{model_type: :artist, service_type: "musicbrainz", access_key: nil})

      linked = artist_fixture(%{name: "Linked"})

      {:ok, linked} =
        Episodical.Model.update_artist(linked, %{
          "provider_id" => provider.id,
          "external_id" => "mb-auto"
        })

      manual = artist_fixture(%{name: "Manual", should_auto_check: false})

      {:ok, _manual} =
        Episodical.Model.update_artist(manual, %{
          "provider_id" => provider.id,
          "external_id" => "mb-manual"
        })

      # Auto-check is on, but there's nothing to check it against yet
      _unlinked = artist_fixture(%{name: "Unlinked"})

      Episodical.JobHelpers.stub_artist("mb-auto")

      assert UpdateScheduler.enqueue_pending_updates() == 1
      assert Episodical.JobHelpers.wait_for_artist_update(linked.id)

      assert [%{title: "First Album"}] =
               Repo.preload(linked, :albums, force: true).albums
    end

    test "enqueues nothing when no episodic has auto-check enabled" do
      _manual = episodic_fixture(should_auto_check: false)

      assert UpdateScheduler.enqueue_pending_updates() == 0
    end

    test "sweeps the auto-check episodics when the scheduler ticks" do
      token = token_fixture() |> Repo.preload([:provider])
      episodic = episodic_fixture(provider_id: token.provider.id)

      stub_series_response(episodic.external_id)

      send(UpdateScheduler, :tick)

      assert eventually(fn ->
               Enum.any?(
                 Que.Persistence.completed(EpisodicalUpdate),
                 &(&1.arguments == %{"id" => episodic.id})
               )
             end)
    end
  end

  # The test database is seeded with default config rows; these tests start from
  # a clean slate. The sandbox rolls the deletion back after each test, so the
  # seeds remain available to subsequent runs.
  defp clear_config(_) do
    Episodical.Repo.delete_all(Episodical.Model.Config)
    :ok
  end

  # Stubs the provider response for the series lookup the update worker performs,
  # so enqueued jobs can run to completion instead of failing on a missing stub.
  defp stub_series_response(external_id) do
    RequestStub.set_response(
      :get,
      "https://api4.thetvdb.com/v4/series/#{external_id}/extended?meta=episodes&short=true",
      {:ok,
       %{
         status_code: 200,
         body:
           Jason.encode!(%{
             status: "success",
             data: %{
               id: external_id,
               remoteIds: [%{sourceName: "IMDB", id: "tt666"}],
               image: "https://example.com/img.png",
               status: %{name: "continuing"},
               nextAired: "2025-07-19",
               overview: "This is the overview",
               originalLanguage: "eng",
               genres: [],
               episodes: []
             }
           })
       }}
    )
  end

  # Polls `fun` until it returns a truthy value or the timeout elapses, so that
  # assertions on asynchronously processed background jobs are deterministic.
  defp eventually(fun, timeout_ms \\ 5_000, interval_ms \\ 25) do
    cond do
      fun.() ->
        true

      timeout_ms <= 0 ->
        false

      true ->
        Process.sleep(interval_ms)
        eventually(fun, timeout_ms - interval_ms, interval_ms)
    end
  end
end
