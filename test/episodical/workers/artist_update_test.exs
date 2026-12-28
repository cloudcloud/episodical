defmodule Episodical.Workers.ArtistUpdateTest do
  use Episodical.DataCase

  alias Episodical.Audit.Log
  alias Episodical.Model
  alias Episodical.Model.Artist.Album
  alias Episodical.Model.Artist.Song
  alias Episodical.Workers.ArtistUpdate

  import Episodical.ExternalFixtures
  import Episodical.ModelFixtures

  @moduletag :capture_log

  setup do
    provider =
      provider_fixture(%{
        name: "MusicBrainz",
        model_type: :artist,
        service_type: "musicbrainz",
        access_key: nil
      })

    artist = artist_fixture(%{last_checked_at: nil})

    {:ok, artist} =
      Model.update_artist(artist, %{"provider_id" => provider.id, "external_id" => "mb-worker"})

    %{artist: artist}
  end

  test "loads the albums and songs, then records it", %{artist: artist} do
    Episodical.JobHelpers.stub_artist("mb-worker")

    # Without a Path, there are no files to scan
    assert {:ok, updated, 0} = ArtistUpdate.perform(%{"id" => artist.id})
    assert updated.last_checked_at

    assert [album] = Repo.all(Album) |> Repo.preload(:songs)
    assert album.artist_id == artist.id

    assert {album.title, album.song_count, album.released_at} ==
             {"First Album", 2, ~U[1995-03-13 00:00:00Z]}

    assert album.songs
           |> Enum.sort_by(& &1.track_index)
           |> Enum.map(&{&1.title, &1.length_seconds}) ==
             [{"Opener", 245}, {"Closer", 61}]

    assert [%Log{action_taken: "update_artist", was_success: true, entity_type: "artist"}] =
             Repo.all(Log)
  end

  @tag :tmp_dir
  test "scans the Path after loading and records the result",
       %{artist: artist, tmp_dir: tmp_dir} do
    Episodical.JobHelpers.stub_artist("mb-worker")
    File.mkdir_p!(Path.join([tmp_dir, "some name", "First Album"]))
    File.write!(Path.join([tmp_dir, "some name", "First Album", "02 - Closer.flac"]), "")

    path = Episodical.LocalFixtures.path_fixture(%{name: tmp_dir})
    {:ok, _} = Model.update_artist(artist, %{"path_id" => path.id})

    assert {:ok, _artist, 1} = ArtistUpdate.perform(%{"id" => artist.id})

    assert [%{song: %Song{title: "Closer"}}] =
             Repo.all(Episodical.Local.File) |> Repo.preload(:song)

    assert [
             %Log{action_taken: "scan_files", was_success: true, debug: "1 file matched" <> _},
             %Log{action_taken: "update_artist", was_success: true}
           ] = Repo.all(from l in Log, order_by: l.action_taken)
  end

  test "records a scan that can't run without failing the refresh", %{artist: artist} do
    Episodical.JobHelpers.stub_artist("mb-worker")
    path = Episodical.LocalFixtures.path_fixture(%{name: "/does/not/exist"})
    {:ok, _} = Model.update_artist(artist, %{"path_id" => path.id})

    assert {:ok, _artist, 0} = ArtistUpdate.perform(%{"id" => artist.id})

    assert [%Log{action_taken: "scan_files", was_success: false}, %Log{was_success: true}] =
             Repo.all(from l in Log, order_by: l.action_taken)
  end

  test "records a failure when the provider can't be read", %{artist: artist} do
    RequestStub.set_response(
      :get,
      "https://musicbrainz.org/ws/2/artist/mb-worker?fmt=json",
      {:ok, %{status_code: 404, body: "{}"}}
    )

    assert_raise RuntimeError, ~r/not_found/, fn -> ArtistUpdate.perform(%{"id" => artist.id}) end

    ArtistUpdate.on_failure(%{"id" => artist.id}, :not_found)
    assert [%Log{action_taken: "update_artist", was_success: false}] = Repo.all(Log)
  end

  describe "Model.store_artist_discography/2" do
    test "updates albums and songs in place, keeping ones no longer listed", %{artist: artist} do
      first = %{
        "albums" => [
          album("rg-1", "Debut", ~D[2001-02-03], [
            song("rec-1", "One", 1),
            song("rec-2", "Two", 2)
          ]),
          album("rg-2", "Dropped Later", nil, [])
        ]
      }

      assert {:ok, _} = Model.store_artist_discography(artist, first)
      [debut_id] = Repo.all(from a in Album, where: a.external_id == "rg-1", select: a.id)

      # The provider renames the album, reorders its songs and drops one album
      second = %{
        "albums" => [
          album("rg-1", "Debut (Renamed)", ~D[2001-02-03], [
            song("rec-2", "Two", 1),
            song("rec-1", "One", 2),
            song("rec-3", "Three", 3)
          ])
        ]
      }

      assert {:ok, _} = Model.store_artist_discography(artist, second)

      assert Repo.aggregate(Album, :count) == 2
      debut = Repo.get!(Album, debut_id) |> Repo.preload(:songs)
      assert {debut.title, debut.song_count} == {"Debut (Renamed)", 3}

      assert debut.songs |> Enum.sort_by(& &1.track_index) |> Enum.map(& &1.title) ==
               ["Two", "One", "Three"]

      assert Repo.aggregate(Song, :count) == 3
    end

    test "keeps another Artist's album with the same provider id apart", %{artist: artist} do
      other = artist_fixture(%{name: "Other"})
      data = %{"albums" => [album("rg-shared", "Split", nil, [song("rec-1", "One", 1)])]}

      assert {:ok, _} = Model.store_artist_discography(artist, data)
      assert {:ok, _} = Model.store_artist_discography(other, data)

      assert Repo.aggregate(Album, :count) == 2
      assert Repo.aggregate(Song, :count) == 2
    end
  end

  defp album(id, title, date, songs),
    do: %{"id" => id, "title" => title, "released_at" => date, "songs" => songs}

  defp song(id, title, index),
    do: %{"id" => id, "title" => title, "track_index" => index, "length_seconds" => nil}
end
