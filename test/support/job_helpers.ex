defmodule Episodical.JobHelpers do
  @moduledoc """
  Helpers for tests that start background jobs.

  A job still running when its test ends loses the test's database connection
  and fails noisily, so tests that start one should wait for it to finish.
  """

  alias Episodical.Workers.ArtistUpdate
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
  Waits until the ArtistUpdate job for `artist_id` has finished, whether it
  completed or failed. Returns `true`, or `false` on timeout.
  """
  @spec wait_for_artist_update(binary(), non_neg_integer()) :: boolean()
  def wait_for_artist_update(artist_id, timeout_ms \\ 5_000) do
    wait_for_job(ArtistUpdate, %{"id" => artist_id}, timeout_ms)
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

  @doc """
  Stubs MusicBrainz's responses for the artist `mbid` with one album of two
  songs, so a refresh job for it completes.
  """
  @spec stub_artist(String.t()) :: :ok
  def stub_artist(mbid) do
    api = "https://musicbrainz.org/ws/2"

    groups =
      URI.encode_query([
        {"artist", mbid},
        {"type", "album|ep"},
        {"fmt", "json"},
        {"limit", 100},
        {"offset", 0}
      ])

    releases =
      URI.encode_query([
        {"release-group", "#{mbid}-album"},
        {"status", "official"},
        {"inc", "recordings"},
        {"fmt", "json"},
        {"limit", 25}
      ])

    stub_json("#{api}/artist/#{mbid}?fmt=json", %{"id" => mbid, "name" => "Artist #{mbid}"})

    stub_json("#{api}/release-group?#{groups}", %{
      "release-group-count" => 1,
      "release-groups" => [
        %{
          "id" => "#{mbid}-album",
          "title" => "First Album",
          "primary-type" => "Album",
          "secondary-types" => [],
          "first-release-date" => "1995-03-13"
        }
      ]
    })

    stub_json("#{api}/release?#{releases}", %{
      "releases" => [
        %{
          "date" => "1995-03-13",
          "media" => [
            %{
              "position" => 1,
              "tracks" => [
                %{
                  "title" => "Opener",
                  "length" => 245_000,
                  "recording" => %{"id" => "#{mbid}-1"}
                },
                %{"title" => "Closer", "length" => 61_000, "recording" => %{"id" => "#{mbid}-2"}}
              ]
            }
          ]
        }
      ]
    })
  end

  defp stub_json(url, body) do
    RequestStub.set_response(:get, url, {:ok, %{status_code: 200, body: Jason.encode!(body)}})
  end
end
