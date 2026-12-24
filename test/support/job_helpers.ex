defmodule Episodical.JobHelpers do
  @moduledoc """
  Helpers for tests that start background jobs.

  A job still running when its test ends loses the test's database connection
  and fails noisily, so tests that start one should wait for it to finish.
  """

  alias Episodical.Workers.EpisodicalUpdate

  @doc """
  Waits until the EpisodicalUpdate job for `episodic_id` has finished, whether
  it completed or failed. Returns `true`, or `false` on timeout.
  """
  @spec wait_for_update(binary(), non_neg_integer()) :: boolean()
  def wait_for_update(episodic_id, timeout_ms \\ 5_000) do
    wait_for_job(EpisodicalUpdate, %{"id" => episodic_id}, timeout_ms)
  end

  @doc """
  Waits until a `worker` job with `arguments` has finished, whether it
  completed or failed. Returns `true`, or `false` on timeout.
  """
  @spec wait_for_job(module(), map(), non_neg_integer()) :: boolean()
  def wait_for_job(worker, arguments, timeout_ms \\ 5_000) do
    finished? =
      Enum.any?(
        Que.Persistence.completed(worker) ++ Que.Persistence.failed(worker),
        &(&1.arguments == arguments)
      )

    cond do
      finished? ->
        true

      timeout_ms <= 0 ->
        false

      true ->
        Process.sleep(25)
        wait_for_job(worker, arguments, timeout_ms - 25)
    end
  end

  @doc """
  Stubs TheTVDB's series response for `external_id` with a minimal, valid
  series, so a refresh job for it completes.
  """
  @spec stub_series(String.t() | integer()) :: :ok
  def stub_series(external_id) do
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
               remoteIds: [%{sourceName: "IMDB", id: "tt#{external_id}"}],
               image: "https://example.com/img.png",
               status: %{name: "continuing"},
               nextAired: "",
               overview: "Overview",
               originalLanguage: "eng",
               genres: [],
               episodes: []
             }
           })
       }}
    )
  end
end
