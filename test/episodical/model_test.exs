defmodule Episodical.ModelTest do
  use Episodical.DataCase

  alias Episodical.Model

  describe "episodics" do
    alias Episodical.Model.Episodic

    import Episodical.LocalFixtures
    import Episodical.ModelFixtures

    @invalid_attrs %{
      status: nil,
      title: nil,
      release_year: nil,
      last_checked_at: nil,
      external_id: nil
    }

    test "list_episodics/0 returns all episodics" do
      episodic = episodic_fixture()

      assert [episodic |> Episodical.Repo.preload([:episodes, :genres])] ==
               Model.list_episodics()
    end

    test "list_episodics_sorted/1 sorts by title by default" do
      episodic_fixture(%{title: "Bravo"})
      episodic_fixture(%{title: "Alpha"})
      episodic_fixture(%{title: "Charlie"})

      {episodics, flop} = Model.list_episodics_sorted(%{})

      assert Enum.map(episodics, & &1.title) == ["Alpha", "Bravo", "Charlie"]
      assert List.first(flop.order_by) == :title
    end

    test "list_episodics_sorted/1 sorts by several columns" do
      episodic_fixture(%{title: "B", release_year: 2001})
      episodic_fixture(%{title: "A", release_year: 2001})
      episodic_fixture(%{title: "C", release_year: 1999})

      {episodics, _flop} =
        Model.list_episodics_sorted(%{
          "order_by" => ["release_year", "title"],
          "order_directions" => ["desc", "asc"]
        })

      assert Enum.map(episodics, & &1.title) == ["A", "B", "C"]
    end

    test "list_episodics_sorted/1 counts episodes and matched files, and sorts by them" do
      few = episodic_fixture(%{title: "Few"})
      many = episodic_fixture(%{title: "Many"})

      episode = episode_fixture(%{season: 1, index: 1, episodic_id: few.id})

      for index <- 1..3,
          do: episode_fixture(%{season: 1, index: index, episodic_id: many.id})

      {:ok, _file} =
        Episodical.Local.create_file(%{
          "name" => "Few.S01E01.mkv",
          "episodic" => few,
          "episode" => episode
        })

      {episodics, _flop} =
        Model.list_episodics_sorted(%{
          "order_by" => ["episode_count"],
          "order_directions" => ["desc"]
        })

      assert [
               %Episodic{title: "Many", episode_count: 3, file_count: 0},
               %Episodic{title: "Few", episode_count: 1, file_count: 1}
             ] = episodics

      {episodics, _flop} =
        Model.list_episodics_sorted(%{
          "order_by" => ["file_count"],
          "order_directions" => ["desc"]
        })

      assert Enum.map(episodics, & &1.title) == ["Few", "Many"]
    end

    test "list_episodics_sorted/1 only counts specials that have a file" do
      episodic = episodic_fixture(%{title: "With Specials"})

      for index <- 1..2, do: episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})

      [special | _] =
        for index <- 1..3,
            do: episode_fixture(%{season: 0, index: index, episodic_id: episodic.id})

      # One of the three specials has a file
      {:ok, _file} =
        Episodical.Local.create_file(%{
          "name" => "With.Specials.S00E01.mkv",
          "episodic" => episodic,
          "episode" => special
        })

      {[episodic], _flop} = Model.list_episodics_sorted(%{})

      # Two regular episodes plus the one special with a file
      assert episodic.episode_count == 3
      assert episodic.file_count == 1
    end

    test "list_episodics_sorted/1 counts watched episodes among the counted ones, and sorts by them" do
      episodic_fixture(%{title: "Unwatched"})
      watched = episodic_fixture(%{title: "Watched"})

      episode =
        episode_fixture(%{season: 1, index: 1, is_watched: true, episodic_id: watched.id})

      episode_fixture(%{season: 1, index: 2, is_watched: false, episodic_id: watched.id})
      # A watched special without a file isn't counted, so isn't counted as watched
      episode_fixture(%{season: 0, index: 1, is_watched: true, episodic_id: watched.id})

      # Two files on the one episode still count it as watched once
      for name <- ["Watched.S01E01.mkv", "Watched.S01E01.srt"] do
        {:ok, _file} =
          Episodical.Local.create_file(%{
            "name" => name,
            "episodic" => watched,
            "episode" => episode
          })
      end

      {episodics, _flop} =
        Model.list_episodics_sorted(%{
          "order_by" => ["watched_count"],
          "order_directions" => ["desc"]
        })

      assert [
               %Episodic{title: "Watched", episode_count: 2, watched_count: 1},
               %Episodic{title: "Unwatched", episode_count: 0, watched_count: 0}
             ] = episodics
    end

    test "list_episodics_sorted/1 only counts unaired episodes that have a file" do
      episodic = episodic_fixture(%{title: "Airing"})
      future = DateTime.add(DateTime.utc_now(), 7, :day)

      for index <- 1..2, do: episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})

      [early | _] =
        for index <- 3..5,
            do:
              episode_fixture(%{
                season: 1,
                index: index,
                released_at: future,
                episodic_id: episodic.id
              })

      # One unaired episode already has a file (e.g. an early release)
      {:ok, _file} =
        Episodical.Local.create_file(%{
          "name" => "Airing.S01E03.mkv",
          "episodic" => episodic,
          "episode" => early
        })

      {[episodic], _flop} =
        Model.list_episodics_sorted(%{"order_by" => ["file_progress"]})

      # Two aired episodes plus the one unaired episode with a file
      assert episodic.episode_count == 3
      assert episodic.file_count == 1
      # One of the three counted episodes has a file
      assert_in_delta episodic.file_progress, 100 / 3, 0.001
    end

    test "list_episodics_sorted/1 sorts Files by the share of episodes collected" do
      # {title, episodes, episodes with a file}
      for {title, episodes, collected} <- [
            {"Seven of Ten", 10, 7},
            {"Three of Three", 3, 3},
            {"None of Three", 3, 0},
            {"One of Two", 2, 1},
            {"No Episodes", 0, 0}
          ] do
        episodic = episodic_fixture(%{title: title})

        for index <- 1..episodes//1 do
          episode = episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})

          if index <= collected do
            {:ok, _file} =
              Episodical.Local.create_file(%{
                "name" => "#{title}.S01E0#{index}.mkv",
                "episodic" => episodic,
                "episode" => episode
              })
          end
        end
      end

      sorted = fn direction ->
        {episodics, _flop} =
          Model.list_episodics_sorted(%{
            "order_by" => ["file_progress"],
            "order_directions" => [direction]
          })

        Enum.map(episodics, &{&1.title, &1.file_progress})
      end

      # Lowest share collected first: 7/10 is missing more episodes than 1/2,
      # but is further along. With nothing to collect, No Episodes is complete.
      assert [
               {"None of Three", +0.0},
               {"One of Two", 50.0},
               {"Seven of Ten", 70.0},
               {_, 100.0},
               {_, 100.0}
             ] = sorted.("asc")

      assert [{_, 100.0}, {_, 100.0}, {"Seven of Ten", 70.0}, {"One of Two", 50.0}, _] =
               sorted.("desc")
    end

    test "list_episodics_sorted/1 counts an episodic with no episodes as zero" do
      episodic_fixture(%{title: "Empty"})

      assert {[%Episodic{episode_count: 0, file_count: 0}], _flop} =
               Model.list_episodics_sorted(%{})
    end

    test "list_episodics_sorted/1 ignores fields that can't be sorted" do
      episodic_fixture(%{title: "B"})
      episodic_fixture(%{title: "A"})

      {episodics, flop} =
        Model.list_episodics_sorted(%{"order_by" => ["overview"], "order_directions" => ["desc"]})

      assert length(episodics) == 2
      refute :overview in (flop.order_by || [])
    end

    test "get_episodic!/1 returns the episodic with given id" do
      episodic = episodic_fixture()
      assert Model.get_episodic!(episodic.id) == episodic
    end

    test "list_auto_check_episodics/0 returns only the auto-check enabled episodics" do
      auto = episodic_fixture(should_auto_check: true)
      _manual = episodic_fixture(should_auto_check: false)

      ids = Model.list_auto_check_episodics() |> Enum.map(& &1.id)

      assert ids == [auto.id]
    end

    test "create_episodic/1 with valid data creates a episodic" do
      valid_attrs = %{
        status: "some status",
        title: "some title",
        release_year: 42,
        last_checked_at: ~U[2025-02-07 10:15:00.000000Z],
        external_id: "some external_id"
      }

      assert {:ok, %Episodic{} = episodic} = Model.create_episodic(valid_attrs)
      assert episodic.status == "some status"
      assert episodic.title == "some title"
      assert episodic.release_year == 42
      assert episodic.last_checked_at == ~U[2025-02-07 10:15:00.000000Z]
      assert episodic.external_id == "some external_id"
    end

    test "create_episodic/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_episodic(@invalid_attrs)
    end

    test "update_episodic/2 with valid data updates the episodic" do
      episodic = episodic_fixture()

      update_attrs = %{
        status: "some updated status",
        title: "some updated title",
        release_year: 43,
        last_checked_at: ~U[2025-02-08 10:15:00.000000Z],
        external_id: "some updated external_id"
      }

      assert {:ok, %Episodic{} = episodic} = Model.update_episodic(episodic, update_attrs)
      assert episodic.status == "some updated status"
      assert episodic.title == "some updated title"
      assert episodic.release_year == 43
      assert episodic.last_checked_at == ~U[2025-02-08 10:15:00.000000Z]
      assert episodic.external_id == "some updated external_id"
    end

    test "update_episodic/2 with invalid data returns error changeset" do
      episodic = episodic_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_episodic(episodic, @invalid_attrs)
      assert episodic == Model.get_episodic!(episodic.id)
    end

    test "update_episodic/2 associates a path given as path_id" do
      path = path_fixture()
      episodic = episodic_fixture()

      assert {:ok, %Episodic{}} = Model.update_episodic(episodic, %{"path_id" => path.id})
      assert Model.get_episodic!(episodic.id).path_id == path.id
    end

    test "update_episodic/2 rejects a path_id that does not exist" do
      episodic = episodic_fixture()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Model.update_episodic(episodic, %{"path_id" => Ecto.UUID.generate()})

      assert %{path_id: ["does not exist"]} = errors_on(changeset)
    end

    test "update_episodic/2 detaches the path when an empty path_id is given" do
      path = path_fixture()
      episodic = episodic_fixture()

      {:ok, _} = Model.update_episodic(episodic, %{"path_id" => path.id})
      assert Model.get_episodic!(episodic.id).path_id == path.id

      {:ok, _} = Model.update_episodic(Model.get_episodic!(episodic.id), %{"path_id" => ""})
      assert Model.get_episodic!(episodic.id).path_id == nil
    end

    test "update_episodic/2 leaves the path association untouched when no path_id is given" do
      path = path_fixture()
      episodic = episodic_fixture()

      {:ok, _} = Model.update_episodic(episodic, %{"path_id" => path.id})
      {:ok, _} = Model.update_episodic(episodic, %{"title" => "some updated title"})

      assert Model.get_episodic!(episodic.id).path_id == path.id
    end

    test "update_episodic/2 applies other attrs when associating a path" do
      path = path_fixture()
      episodic = episodic_fixture()

      {:ok, _} =
        Model.update_episodic(episodic, %{
          "path_id" => path.id,
          "title" => "some updated title"
        })

      assert Model.get_episodic!(episodic.id).title == "some updated title"
      assert Model.get_episodic!(episodic.id).path_id == path.id
    end

    test "delete_episodic/1 deletes the episodic" do
      episodic = episodic_fixture()
      assert {:ok, %Episodic{}} = Model.delete_episodic(episodic)
      assert_raise Ecto.NoResultsError, fn -> Model.get_episodic!(episodic.id) end
    end

    test "delete_episodic/1 unlinks matched files rather than failing" do
      episodic = episodic_fixture()
      episode = episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})

      {:ok, file} =
        Episodical.Local.create_file(%{
          "name" => "Matched.S01E01.mkv",
          "episodic" => episodic,
          "episode" => episode
        })

      assert {:ok, %Episodic{}} = Model.delete_episodic(episodic)
      assert_raise Ecto.NoResultsError, fn -> Model.get_episodic!(episodic.id) end

      file = Episodical.Local.get_file!(file.id)
      assert file.episodic_id == nil
      assert file.episode_id == nil
    end

    test "change_episodic/1 returns a episodic changeset" do
      episodic = episodic_fixture()
      assert %Ecto.Changeset{} = Model.change_episodic(episodic)
    end
  end

  describe "artists" do
    alias Episodical.Model.Artist

    import Episodical.ModelFixtures

    @invalid_attrs %{name: nil, formed_year: nil, base_location: nil, external_id: nil}

    test "list_artists/0 returns all artists" do
      artist = artist_fixture()
      assert Model.list_artists() == [artist]
    end

    test "list_artists_sorted/1 sorts by name by default" do
      artist_fixture(%{name: "Bravo"})
      artist_fixture(%{name: "Alpha"})

      {artists, flop} = Model.list_artists_sorted(%{})

      assert Enum.map(artists, & &1.name) == ["Alpha", "Bravo"]
      assert List.first(flop.order_by) == :name
    end

    test "list_artists_sorted/1 counts songs with files on included albums" do
      artist = artist_fixture(%{name: "Counted"})
      album = album_fixture(%{artist_id: artist.id})
      excluded = album_fixture(%{artist_id: artist.id, is_included: false})

      [first, _second, _third] =
        for index <- 1..3,
            do: song_fixture(%{track_index: index, artist_album_id: album.id})

      extra = song_fixture(%{track_index: 1, artist_album_id: excluded.id})

      # Two files on one song still count as one song with files
      for {name, song} <- [{"a.flac", first}, {"a.mp3", first}, {"b.flac", extra}] do
        {:ok, _file} =
          Episodical.Local.create_file(%{"name" => name, "artist" => artist, "song" => song})
      end

      {[counted], _flop} = Model.list_artists_sorted(%{})

      assert {counted.file_count, counted.song_count} == {1, 3}
      assert_in_delta counted.file_progress, 100 / 3, 0.001
    end

    test "list_artists_sorted/1 sorts Files by the share of songs collected" do
      # {name, songs, songs with a file}
      for {name, songs, collected} <- [
            {"Seven of Ten", 10, 7},
            {"Three of Three", 3, 3},
            {"None of Three", 3, 0},
            {"One of Two", 2, 1},
            {"No Songs", 0, 0}
          ] do
        artist = artist_fixture(%{name: name})
        album = album_fixture(%{artist_id: artist.id})

        for index <- 1..songs//1 do
          song = song_fixture(%{track_index: index, artist_album_id: album.id})

          if index <= collected do
            {:ok, _file} =
              Episodical.Local.create_file(%{
                "name" => "#{name} #{index}.flac",
                "artist" => artist,
                "song" => song
              })
          end
        end
      end

      sorted = fn direction ->
        {artists, _flop} =
          Model.list_artists_sorted(%{
            "order_by" => ["file_progress"],
            "order_directions" => [direction]
          })

        Enum.map(artists, &{&1.name, &1.file_progress})
      end

      # Lowest share collected first: 7/10 is missing more songs than 1/2,
      # but is further along. With nothing to collect, No Songs is complete.
      assert [
               {"None of Three", +0.0},
               {"One of Two", 50.0},
               {"Seven of Ten", 70.0},
               {_, 100.0},
               {_, 100.0}
             ] = sorted.("asc")

      assert [{_, 100.0}, {_, 100.0}, {"Seven of Ten", 70.0}, {"One of Two", 50.0}, _] =
               sorted.("desc")
    end

    test "get_artist!/1 returns the artist with given id" do
      artist = artist_fixture()
      assert Model.get_artist!(artist.id) == artist
    end

    test "create_artist/1 with valid data creates a artist" do
      valid_attrs = %{
        name: "some name",
        formed_year: 42,
        base_location: "some base_location",
        external_id: "some external_id",
        last_checked_at: ~U[2025-02-08 10:15:00.000000Z]
      }

      assert {:ok, %Artist{} = artist} = Model.create_artist(valid_attrs)
      assert artist.name == "some name"
      assert artist.formed_year == 42
      assert artist.base_location == "some base_location"
      assert artist.external_id == "some external_id"
    end

    test "create_artist/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_artist(@invalid_attrs)
    end

    test "update_artist/2 with valid data updates the artist" do
      artist = artist_fixture()

      update_attrs = %{
        name: "some updated name",
        formed_year: 43,
        base_location: "some updated base_location",
        external_id: "some updated external_id"
      }

      assert {:ok, %Artist{} = artist} = Model.update_artist(artist, update_attrs)
      assert artist.name == "some updated name"
      assert artist.formed_year == 43
      assert artist.base_location == "some updated base_location"
      assert artist.external_id == "some updated external_id"
    end

    test "update_artist/2 with invalid data returns error changeset" do
      artist = artist_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_artist(artist, @invalid_attrs)
      assert artist == Model.get_artist!(artist.id)
    end

    test "delete_artist/1 deletes the artist" do
      artist = artist_fixture()
      assert {:ok, %Artist{}} = Model.delete_artist(artist)
      assert_raise Ecto.NoResultsError, fn -> Model.get_artist!(artist.id) end
    end

    test "change_artist/1 returns a artist changeset" do
      artist = artist_fixture()
      assert %Ecto.Changeset{} = Model.change_artist(artist)
    end
  end

  describe "documents" do
    alias Episodical.Model.Document

    import Episodical.ModelFixtures

    @invalid_attrs %{title: nil, author: nil, released_at: nil, external_id: nil, is_read: nil}

    test "list_documents/0 returns all documents" do
      documents = document_fixture()
      assert Model.list_documents() == [documents]
    end

    test "get_document!/1 returns the document with given id" do
      document = document_fixture()
      assert Model.get_document!(document.id) == document
    end

    test "create_document/1 with valid data creates a document" do
      valid_attrs = %{
        title: "some title",
        author: "some author",
        released_at: ~U[2025-02-07 10:16:00Z],
        last_checked_at: ~U[2025-02-07 10:16:00.000000Z],
        is_read: true,
        read_at: ~U[2025-02-08 10:16:00.000000Z]
      }

      assert {:ok, %Document{} = document} = Model.create_document(valid_attrs)
      assert document.title == "some title"
      assert document.author == "some author"
      assert document.released_at == ~U[2025-02-07 10:16:00Z]
      assert document.is_read == true
    end

    test "create_document/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_document(@invalid_attrs)
    end

    test "update_document/2 with valid data updates the document" do
      document = document_fixture()

      update_attrs = %{
        title: "some updated title",
        author: "some updated author",
        released_at: ~U[2025-02-08 10:16:00Z],
        external_id: "some updated external_id",
        is_read: false,
        read_at: ~U[2025-02-08 10:16:00.000000Z]
      }

      assert {:ok, %Document{} = document} = Model.update_document(document, update_attrs)
      assert document.title == "some updated title"
      assert document.author == "some updated author"
      assert document.released_at == ~U[2025-02-08 10:16:00Z]
      assert document.external_id == "some updated external_id"
      assert document.is_read == false
    end

    test "update_document/2 with invalid data returns error changeset" do
      document = document_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_document(document, @invalid_attrs)
      assert document == Model.get_document!(document.id)
    end

    test "delete_document/1 deletes the document" do
      document = document_fixture()
      assert {:ok, %Document{}} = Model.delete_document(document)
      assert_raise Ecto.NoResultsError, fn -> Model.get_document!(document.id) end
    end

    test "change_document/1 returns a document changeset" do
      document = document_fixture()
      assert %Ecto.Changeset{} = Model.change_document(document)
    end
  end

  describe "episodic_episodes" do
    alias Episodical.Model.Episodic.Episode

    import Episodical.ModelFixtures

    @invalid_attrs %{
      index: nil,
      title: nil,
      season: nil,
      released_at: nil,
      is_watched: nil,
      watched_at: nil,
      overview: nil
    }

    test "list_episodic_episodes/0 returns all episodic_episodes" do
      episode = episode_fixture()
      assert Model.list_episodic_episodes() == [episode]
    end

    test "list_upcoming_episodes/1 returns only the next upcoming episode per episodic" do
      today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
      first = episodic_fixture()
      second = episodic_fixture()

      episode_fixture(%{episodic_id: first.id, released_at: DateTime.add(today, 3, :day)})

      first_upcoming =
        episode_fixture(%{episodic_id: first.id, released_at: DateTime.add(today, 1, :day)})

      second_upcoming =
        episode_fixture(%{episodic_id: second.id, released_at: DateTime.add(today, 2, :day)})

      episode_fixture(%{episodic_id: second.id, released_at: DateTime.add(today, -1, :day)})

      assert [first_result, second_result] = Model.list_upcoming_episodes()
      assert first_result.id == first_upcoming.id
      assert second_result.id == second_upcoming.id
    end

    test "list_upcoming_episodes/1 skips Season 0 episodes" do
      today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
      episodic = episodic_fixture()
      specials_only = episodic_fixture()

      episode_fixture(%{
        episodic_id: episodic.id,
        season: 0,
        released_at: DateTime.add(today, 1, :day)
      })

      regular =
        episode_fixture(%{
          episodic_id: episodic.id,
          season: 1,
          released_at: DateTime.add(today, 2, :day)
        })

      episode_fixture(%{
        episodic_id: specials_only.id,
        season: 0,
        released_at: DateTime.add(today, 1, :day)
      })

      assert [result] = Model.list_upcoming_episodes()
      assert result.id == regular.id
    end

    test "list_upcoming_episodes/1 respects the limit" do
      today = DateTime.new!(Date.utc_today(), ~T[00:00:00])

      for days <- 1..3 do
        episodic = episodic_fixture()
        episode_fixture(%{episodic_id: episodic.id, released_at: DateTime.add(today, days, :day)})
      end

      assert length(Model.list_upcoming_episodes(2)) == 2
    end

    test "get_episode!/1 returns the episode with given id" do
      episode = episode_fixture()
      assert Model.get_episode!(episode.id) == episode
    end

    test "create_episode/1 with valid data creates a episode" do
      valid_attrs = %{
        index: 42,
        title: "some title",
        season: 42,
        released_at: ~U[2025-02-07 22:58:00Z],
        is_watched: true,
        watched_at: ~U[2025-02-07 22:58:00Z],
        overview: "some overview"
      }

      assert {:ok, %Episode{} = episode} = Model.create_episode(valid_attrs)
      assert episode.index == 42
      assert episode.title == "some title"
      assert episode.season == 42
      assert episode.released_at == ~U[2025-02-07 22:58:00Z]
      assert episode.is_watched == true
      assert episode.watched_at == ~U[2025-02-07 22:58:00.000000Z]
      assert episode.overview == "some overview"
    end

    test "create_episode/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_episode(@invalid_attrs)
    end

    test "update_episode/2 with valid data updates the episode" do
      episode = episode_fixture()

      update_attrs = %{
        index: 43,
        title: "some updated title",
        season: 43,
        released_at: ~U[2025-02-08 22:58:00Z],
        is_watched: false,
        watched_at: ~U[2025-02-08 22:58:00Z],
        overview: "some updated overview"
      }

      assert {:ok, %Episode{} = episode} = Model.update_episode(episode, update_attrs)
      assert episode.index == 43
      assert episode.title == "some updated title"
      assert episode.season == 43
      assert episode.released_at == ~U[2025-02-08 22:58:00Z]
      assert episode.is_watched == false
      assert episode.watched_at == ~U[2025-02-08 22:58:00.000000Z]
      assert episode.overview == "some updated overview"
    end

    test "update_episode/2 with invalid data returns error changeset" do
      episode = episode_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_episode(episode, @invalid_attrs)
      assert episode == Model.get_episode!(episode.id)
    end

    test "delete_episode/1 deletes the episode" do
      episode = episode_fixture()
      assert {:ok, %Episode{}} = Model.delete_episode(episode)
      assert_raise Ecto.NoResultsError, fn -> Model.get_episode!(episode.id) end
    end

    test "change_episode/1 returns a episode changeset" do
      episode = episode_fixture()
      assert %Ecto.Changeset{} = Model.change_episode(episode)
    end
  end

  describe "artist_albums" do
    alias Episodical.Model.Artist.Album

    import Episodical.ModelFixtures

    @invalid_attrs %{title: nil, released_at: nil, song_count: nil}

    test "list_artist_albums/0 returns all artist_albums" do
      album = album_fixture()
      assert Model.list_artist_albums() == [album]
    end

    test "get_album!/1 returns the album with given id" do
      album = album_fixture()
      assert Model.get_album!(album.id) == album
    end

    test "create_album/1 with valid data creates a album" do
      valid_attrs = %{title: "some title", released_at: ~U[2025-02-07 22:58:00Z], song_count: 42}

      assert {:ok, %Album{} = album} = Model.create_album(valid_attrs)
      assert album.title == "some title"
      assert album.released_at == ~U[2025-02-07 22:58:00Z]
      assert album.song_count == 42
    end

    test "create_album/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_album(@invalid_attrs)
    end

    test "update_album/2 with valid data updates the album" do
      album = album_fixture()

      update_attrs = %{
        title: "some updated title",
        released_at: ~U[2025-02-08 22:58:00Z],
        song_count: 43
      }

      assert {:ok, %Album{} = album} = Model.update_album(album, update_attrs)
      assert album.title == "some updated title"
      assert album.released_at == ~U[2025-02-08 22:58:00Z]
      assert album.song_count == 43
    end

    test "update_album/2 with invalid data returns error changeset" do
      album = album_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_album(album, @invalid_attrs)
      assert album == Model.get_album!(album.id)
    end

    test "delete_album/1 deletes the album" do
      album = album_fixture()
      assert {:ok, %Album{}} = Model.delete_album(album)
      assert_raise Ecto.NoResultsError, fn -> Model.get_album!(album.id) end
    end

    test "change_album/1 returns a album changeset" do
      album = album_fixture()
      assert %Ecto.Changeset{} = Model.change_album(album)
    end
  end

  describe "artist_songs" do
    alias Episodical.Model.Artist.Song

    import Episodical.ModelFixtures

    @invalid_attrs %{title: nil, length_seconds: nil, track_index: nil}

    test "list_artist_songs/0 returns all artist_songs" do
      song = song_fixture()
      assert Model.list_artist_songs() == [song]
    end

    test "get_song!/1 returns the song with given id" do
      song = song_fixture()
      assert Model.get_song!(song.id) == song
    end

    test "create_song/1 with valid data creates a song" do
      valid_attrs = %{title: "some title", length_seconds: 42, track_index: 42}

      assert {:ok, %Song{} = song} = Model.create_song(valid_attrs)
      assert song.title == "some title"
      assert song.length_seconds == 42
      assert song.track_index == 42
    end

    test "create_song/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Model.create_song(@invalid_attrs)
    end

    test "update_song/2 with valid data updates the song" do
      song = song_fixture()
      update_attrs = %{title: "some updated title", length_seconds: 43, track_index: 43}

      assert {:ok, %Song{} = song} = Model.update_song(song, update_attrs)
      assert song.title == "some updated title"
      assert song.length_seconds == 43
      assert song.track_index == 43
    end

    test "update_song/2 with invalid data returns error changeset" do
      song = song_fixture()
      assert {:error, %Ecto.Changeset{}} = Model.update_song(song, @invalid_attrs)
      assert song == Model.get_song!(song.id)
    end

    test "delete_song/1 deletes the song" do
      song = song_fixture()
      assert {:ok, %Song{}} = Model.delete_song(song)
      assert_raise Ecto.NoResultsError, fn -> Model.get_song!(song.id) end
    end

    test "change_song/1 returns a song changeset" do
      song = song_fixture()
      assert %Ecto.Changeset{} = Model.change_song(song)
    end
  end

  describe "config" do
    alias Episodical.Model.Config

    import Episodical.ModelFixtures

    setup :clear_config

    @invalid_attrs %{name: nil, value: nil}

    test "list_config/0 lists all config" do
      config = config_fixture(:episodic_path_layout)

      assert [config] == Model.list_config()
    end

    test "get_config!/1 will return the specified config" do
      config_one = config_fixture(:episodic_path_layout)
      config_two = config_fixture(:episodic_filename_pattern)

      assert config_one == Model.get_config!(config_one.id)
      assert config_two == Model.get_config!(config_two.id)
    end

    test "get_config_by_name/1 will return the specified config or nil" do
      config = config_fixture(:episodic_auto_update_interval)

      assert config == Model.get_config_by_name("episodic_auto_update_interval")
      assert nil == Model.get_config_by_name("no_such_config")
    end

    test "update_config/2 will appropriately update the given config" do
      config = config_fixture(:episodic_path_layout)
      update_attrs = %{value: "something-else"}

      assert {:ok, %Config{} = config} = Model.update_config(config, update_attrs)
      assert config.value == "something-else"
    end

    test "metadata_language/0 returns the active language, normalised" do
      config_fixture(:episodical_language, %{value: " JPN "})

      assert Model.metadata_language() == "jpn"
    end

    test "metadata_language/0 returns nil when the language is inactive or missing" do
      assert Model.metadata_language() == nil

      config_fixture(:episodical_language, %{value: "jpn", is_active: false})
      assert Model.metadata_language() == nil
    end

    test "update_config/2 only accepts a filename pattern with named groups" do
      config = config_fixture(:episodic_filename_pattern)
      named = ".+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)"

      assert {:ok, %Config{value: ^named}} = Model.update_config(config, %{value: named})

      assert {:error, changeset} =
               Model.update_config(config, %{value: ".+\\.S(\\d+)E(\\d+)\\.([a-z0-9]+)"})

      assert %{value: [message]} = errors_on(changeset)
      assert message =~ "must have named episode and season group(s)"

      assert {:error, changeset} = Model.update_config(config, %{value: "(?<season>"})
      assert %{value: ["is not a valid regex: " <> _]} = errors_on(changeset)
    end

    test "the default filename pattern captures every episode of a multi-episode file" do
      pattern = ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)(?:\\..*)?\\.([a-z0-9]+)$"

      assert Config.filename_pattern_problem(pattern) == nil

      assert %{"season" => "01", "episode" => "E02E03E04"} =
               Regex.named_captures(Regex.compile!(pattern), "The.Bear.S01E02E03E04.mkv")

      assert %{"season" => "01", "episode" => "E05"} =
               Regex.named_captures(Regex.compile!(pattern), "The.Bear.S01E05.mkv")

      assert %{"season" => "01", "episode" => "E05"} =
               Regex.named_captures(Regex.compile!(pattern), "The.Bear.S01E05.Fishfry.mkv")

      assert %{"season" => "01", "episode" => "E02E03"} =
               Regex.named_captures(
                 Regex.compile!(pattern),
                 "The.Bear.S01E02E03.Fishfry.1080p.WEB.x264.mkv"
               )
    end

    test "Config.filename_pattern_problem/1 names what's missing" do
      assert Config.filename_pattern_problem("S(?<season>\\d+)E(?<episode>\\d+)") == nil
      assert Config.filename_pattern_problem("S(?<season>\\d+)E(\\d+)") =~ "named episode group"
    end

    test "Config.video_extensions/1 accepts commas, spaces, dots, and any case" do
      assert Config.video_extensions(" MKV,.mp4  avi,,mkv\n.Ts ") == ~w(.mkv .mp4 .avi .ts)
    end

    test "update_config/2 only accepts a usable list of video extensions" do
      config = config_fixture(:episodic_video_extensions)

      assert {:ok, %Config{value: "mkv, webm"}} =
               Model.update_config(config, %{value: "mkv, webm"})

      assert {:error, changeset} = Model.update_config(config, %{value: " , . "})

      assert %{value: ["must list at least one extension, such as mkv, mp4, avi"]} =
               errors_on(changeset)

      assert {:error, changeset} = Model.update_config(config, %{value: "mkv, tar.gz, *"})
      assert %{value: [message]} = errors_on(changeset)
      assert message =~ ".tar.gz, .*"
    end

    test "update_config/2 only accepts a language code for the language" do
      config = config_fixture(:episodical_language)

      assert {:ok, %Config{value: "jpn"}} = Model.update_config(config, %{value: "jpn"})

      assert {:error, changeset} = Model.update_config(config, %{value: "../jpn"})

      assert %{value: ["must be a TheTVDB language code, such as eng or jpn"]} =
               errors_on(changeset)
    end

    test "update_config/2 with invalid attrs will return error changeset" do
      config = config_fixture(:episodic_path_layout)

      assert {:error, %Ecto.Changeset{}} = Model.update_config(config, @invalid_attrs)
      assert config == Model.get_config!(config.id)
    end
  end

  describe "#file_find_matching_episode" do
    import Episodical.ModelFixtures

    setup [:setup_episodes]

    test "links a found file to the matching episode", %{episodic: episodic, episode: episode} do
      matches = %{"season" => "1", "episode" => "1"}

      assert Model.file_find_matching_episode(episodic, matches, "Show.S01E01.mkv")

      assert [file] = Episodical.Local.list_files()
      assert file.name == "Show.S01E01.mkv"
      assert file.episodic_id == episodic.id
      assert file.episode_id == episode.id
    end

    test "links a file covering several episodes to each one",
         %{episodic: episodic, episode: episode, episode_two: episode_two} do
      matches = %{"season" => "1", "episode" => "E01E02"}

      assert Model.file_find_matching_episode(episodic, matches, "Show.S01E01E02.mkv")

      files = Episodical.Local.list_files()
      assert Enum.all?(files, &(&1.name == "Show.S01E01E02.mkv"))
      linked = files |> Enum.map(& &1.episode_id) |> Enum.sort()
      assert linked == Enum.sort([episode.id, episode_two.id])
    end

    test "links the known episodes of a multi-episode file and skips the rest",
         %{episodic: episodic, episode_two: episode_two} do
      # Season 1 only has episodes 1 and 2
      matches = %{"season" => "1", "episode" => "E02E03"}

      assert Model.file_find_matching_episode(episodic, matches, "Show.S01E02E03.mkv")
      assert [%{episode_id: id}] = Episodical.Local.list_files()
      assert id == episode_two.id
    end

    test "does not link a file when no episode matches the captures", %{episodic: episodic} do
      matches = %{"season" => "9", "episode" => "9"}

      refute Model.file_find_matching_episode(episodic, matches, "Show.S09E09.mkv")
      assert [] = Episodical.Local.list_files()
    end

    test "does not raise when the pattern provides no named captures", %{episodic: episodic} do
      # A positional-only pattern yields an empty match map, and a file that
      # does not match the pattern at all yields nil. Neither may crash.
      refute Model.file_find_matching_episode(episodic, %{}, "Show.S01E01.mkv")
      refute Model.file_find_matching_episode(episodic, nil, "Show.S01E01.mkv")

      assert [] = Episodical.Local.list_files()
    end

    test "reports a matching file that can't be saved", %{episodic: episodic} do
      # Episodes whose ids don't exist in the database make the save fail
      # after the match, the way a real problem would
      missing_episodes = Enum.map(episodic.episodes, &%{&1 | id: Ecto.UUID.generate()})
      episodic = %{episodic | episodes: missing_episodes}
      matches = %{"season" => "1", "episode" => "1"}

      assert {:error, reason} =
               Model.file_find_matching_episode(episodic, matches, "Show.S01E01.mkv")

      assert reason =~ "expected at least one result"
      assert [] = Episodical.Local.list_files()
    end

    test "does not raise when captures do not parse as integers", %{episodic: episodic} do
      matches = %{"season" => "one", "episode" => "1"}

      refute Model.file_find_matching_episode(episodic, matches, "Show.S01E01.mkv")
      assert [] = Episodical.Local.list_files()
    end

    defp setup_episodes(_) do
      episodic = episodic_fixture()

      episode = episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_two = episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})

      # file_find_matching_episode expects loaded associations, the same way
      # the update worker preloads them before discovery runs.
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      %{episodic: episodic, episode: episode, episode_two: episode_two}
    end
  end

  # The test database is seeded with default config rows; tests that assert on
  # exact config state start from a clean slate. The sandbox rolls the deletion
  # back after each test, so the seeds remain available to subsequent runs.
  defp clear_config(_) do
    Episodical.Repo.delete_all(Episodical.Model.Config)
    :ok
  end
end
