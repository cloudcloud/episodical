defmodule Episodical.LocalTest do
  use Episodical.DataCase

  alias Episodical.Local

  describe "paths" do
    alias Episodical.Local.Path

    import Episodical.LocalFixtures
    import Episodical.ModelFixtures

    @invalid_attrs %{name: nil, last_checked_at: nil, should_auto_check: nil}
    @video_extensions ~w(.avi .mkv .mp4)

    test "list_paths/0 returns all paths" do
      path = path_fixture()
      assert Local.list_paths() == [path]
    end

    test "get_path!/1 returns the path with given id" do
      path = path_fixture()
      assert Local.get_path!(path.id) == path
    end

    test "create_path/1 with valid data creates a path" do
      valid_attrs = %{
        name: "some name",
        last_checked_at: ~U[2025-02-07 22:58:00.000000Z],
        should_auto_check: true
      }

      assert {:ok, %Path{} = path} = Local.create_path(valid_attrs)
      assert path.name == "some name"
      assert path.last_checked_at == ~U[2025-02-07 22:58:00.000000Z]
      assert path.should_auto_check == true
    end

    test "create_path/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Local.create_path(@invalid_attrs)
    end

    test "update_path/2 with valid data updates the path" do
      path = path_fixture()

      update_attrs = %{
        name: "some updated name",
        last_checked_at: ~U[2025-02-08 22:58:00.000000Z],
        should_auto_check: false
      }

      assert {:ok, %Path{} = path} = Local.update_path(path, update_attrs)
      assert path.name == "some updated name"
      assert path.last_checked_at == ~U[2025-02-08 22:58:00.000000Z]
      assert path.should_auto_check == false
    end

    test "update_path/2 with invalid data returns error changeset" do
      path = path_fixture()
      assert {:error, %Ecto.Changeset{}} = Local.update_path(path, @invalid_attrs)
      assert path == Local.get_path!(path.id)
    end

    test "delete_path/1 deletes the path" do
      path = path_fixture()
      assert {:ok, %Path{}} = Local.delete_path(path)
      assert_raise Ecto.NoResultsError, fn -> Local.get_path!(path.id) end
    end

    test "delete_path/1 detaches episodics that use the path" do
      path = path_fixture()
      episodic = Episodical.ModelFixtures.episodic_fixture()
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      assert {:ok, %Path{}} = Local.delete_path(path)
      assert Episodical.Model.get_episodic!(episodic.id).path_id == nil
    end

    test "delete_path/1 detaches artists that use the path" do
      path = path_fixture()
      artist = Episodical.ModelFixtures.artist_fixture()
      {:ok, _} = Episodical.Model.update_artist(artist, %{"path_id" => path.id})

      assert {:ok, %Path{}} = Local.delete_path(path)
      assert Episodical.Model.get_artist!(artist.id).path_id == nil
    end

    test "change_path/1 returns a path changeset" do
      path = path_fixture()
      assert %Ecto.Changeset{} = Local.change_path(path)
    end

    test "use_path_layout/2 will produce specific regex for different options" do
      episodic = episodic_fixture(%{title: "Some Title"})

      [
        %{
          opt: ":upper_word_title/:upper_word_season/:files",
          result: [~r/^Some\ Title$/, ~r/^Season \d+$/, ~r/^(.+)$/]
        },
        %{
          opt: ":lower_word_title/:upper_word_season/:files",
          result: [~r/^some\ title$/, ~r/^Season \d+$/, ~r/^(.+)$/]
        },
        %{
          opt: ":upper_snake_word_title/:numerical_season/:files",
          result: [~r/^Some_Title$/, ~r/^\d+$/, ~r/^(.+)$/]
        },
        %{
          opt: ":lower_snake_word_title/:numerical_prefix_season/:files",
          result: [~r/^some_title$/, ~r/^\d+$/, ~r/^(.+)$/]
        },
        %{
          opt: ":upper_camel_word_title/:numerical_season/:files",
          result: [~r/^Some\-Title$/, ~r/^\d+$/, ~r/^(.+)$/]
        },
        %{
          opt: ":lower_camel_word_title/:upper_word_season/:files",
          result: [~r/^some\-title$/, ~r/^Season \d+$/, ~r/^(.+)$/]
        }
      ]
      |> Enum.each(fn entry ->
        config = %Episodical.Model.Config{name: "episodic_path_layout", value: entry[:opt]}
        assert Path.use_path_layout(config, episodic) == {:ok, entry[:result]}
      end)
    end

    test "use_path_layout/2 matches punctuation in titles literally" do
      episodic = episodic_fixture(%{title: "What If...? (2021)"})
      config = %Episodical.Model.Config{value: ":upper_word_title/:upper_word_season/:files"}

      assert {:ok, [title, _season, _files]} = Path.use_path_layout(config, episodic)
      assert Regex.match?(title, "What If...? (2021)")
      refute Regex.match?(title, "What If (2021)")
      refute Regex.match?(title, "What If...? (2021) Extras")
    end

    test "use_path_layout/2 returns an error for an invalid layout" do
      episodic = episodic_fixture()

      assert {:error, _} = Path.use_path_layout(%Episodical.Model.Config{value: "(["}, episodic)

      assert {:error, :empty_layout} =
               Path.use_path_layout(%Episodical.Model.Config{value: "/"}, episodic)
    end

    test "find_matching_files/3 will find some files that match a given pattern" do
      path = path_fixture(%{name: "test/test_data/"})

      assert Path.find_matching_files(
               path,
               [~r/^Episodic$/, ~r/^Season 1$/, ~r/^(.+)$/],
               @video_extensions
             ) ==
               {:ok,
                [
                  "#{path.name}Episodic/Season 1/Episodic.S01E01.mkv",
                  "#{path.name}Episodic/Season 1/Episodic.S01E02.avi"
                ]}
    end

    test "find_matching_files/3 will not find non-matching files" do
      path = path_fixture(%{name: "test/test_data/"})

      assert Path.find_matching_files(
               path,
               [~r/^Some Ep$/, ~r/^Season 1$/, ~r/^(.+)$/],
               @video_extensions
             ) ==
               {:ok, []}
    end

    test "find_matching_files/3 will return symlinks if found" do
      path = path_fixture(%{name: "test/test_data/"})

      assert Path.find_matching_files(
               path,
               [~r/^Other Ep$/, ~r/^Season 1$/, ~r/^(.+)$/],
               @video_extensions
             ) ==
               {:ok,
                [
                  "#{path.name}Other Ep/Season 1/Other.Ep.S01E01.mkv",
                  "#{path.name}Other Ep/Season 1/Other.Ep.S01E02.mkv",
                  "#{path.name}Other Ep/Season 1/Other.Ep.S01E03.mkv"
                ]}
    end

    test "find_matching_files/3 finds files across every matching season folder" do
      path = path_fixture(%{name: "test/test_data/"})

      assert {:ok, files} =
               Path.find_matching_files(
                 path,
                 [~r/^Episodic$/, ~r/^Season \d+$/, ~r/^(.+)$/],
                 @video_extensions
               )

      assert files == [
               "#{path.name}Episodic/Season 1/Episodic.S01E01.mkv",
               "#{path.name}Episodic/Season 1/Episodic.S01E02.avi",
               "#{path.name}Episodic/Season 2/Episodic.S02E01.mkv"
             ]
    end

    @tag :tmp_dir
    test "find_matching_files/3 only opens folders that match the layout", %{tmp_dir: tmp_dir} do
      season = Elixir.Path.join([tmp_dir, "Show", "Season 1"])
      File.mkdir_p!(season)
      File.write!(Elixir.Path.join(season, "Show.S01E01.mkv"), "")
      # Folders in a season aren't files, and aren't descended into
      File.mkdir_p!(Elixir.Path.join([season, "Extras"]))

      # Another series the walk must never open
      other = Elixir.Path.join(tmp_dir, "Other Show")
      File.mkdir_p!(other)
      File.chmod!(other, 0o000)
      on_exit(fn -> File.chmod(other, 0o755) end)

      path = path_fixture(%{name: tmp_dir})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert Path.find_matching_files(
                   path,
                   [~r/^Show$/, ~r/^Season \d+$/, ~r/^(.+)$/],
                   @video_extensions
                 ) ==
                   {:ok, [Elixir.Path.join(season, "Show.S01E01.mkv")]}
        end)

      refute log =~ "Other Show"
    end

    @tag :tmp_dir
    test "find_matching_files/3 returns only files with a listed extension", %{tmp_dir: tmp_dir} do
      season = Elixir.Path.join([tmp_dir, "Show", "Season 1"])
      File.mkdir_p!(season)

      for name <-
            ~w(Show.S01E01.mkv Show.S01E01.srt Show.S01E01.nfo Show.S01E02.MP4 poster.jpg Show.S01E03) do
        File.write!(Elixir.Path.join(season, name), "")
      end

      path = path_fixture(%{name: tmp_dir})

      assert Path.find_matching_files(
               path,
               [~r/^Show$/, ~r/^Season \d+$/, ~r/^(.+)$/],
               @video_extensions
             ) ==
               {:ok,
                [
                  Elixir.Path.join(season, "Show.S01E01.mkv"),
                  Elixir.Path.join(season, "Show.S01E02.MP4")
                ]}

      assert Path.find_matching_files(path, [~r/^Show$/, ~r/^Season \d+$/, ~r/^(.+)$/], [".srt"]) ==
               {:ok, [Elixir.Path.join(season, "Show.S01E01.srt")]}
    end
  end

  describe "episodic candidates" do
    alias Episodical.Local.Path

    import Episodical.LocalFixtures
    import Episodical.ModelFixtures

    test "title_from_folder/2 reverses each title placeholder" do
      for {layout, folder, title} <- [
            {":upper_word_title/:upper_word_season/:files", "Breaking Bad", "Breaking Bad"},
            {":lower_word_title/:files", "breaking bad", "Breaking Bad"},
            {":upper_snake_word_title/:files", "Breaking_Bad", "Breaking Bad"},
            {":upper_camel_word_title/:files", "Breaking-Bad", "Breaking Bad"},
            {":lower_snake_word_title/:files", "breaking_bad", "Breaking Bad"},
            {":lower_camel_word_title/:files", "breaking-bad", "Breaking Bad"},
            {"TV - :upper_word_title/:files", "TV - The Wire", "The Wire"}
          ] do
        assert Path.title_from_folder(%Episodical.Model.Config{value: layout}, folder) ==
                 {:ok, title},
               "#{layout} with #{folder}"
      end
    end

    test "title_from_folder/2 needs a title placeholder in the first layout part" do
      config = %Episodical.Model.Config{value: "Season :numerical_season/:upper_word_title"}
      assert Path.title_from_folder(config, "Season 1") == :error

      config = %Episodical.Model.Config{value: "TV - :upper_word_title/:files"}
      assert Path.title_from_folder(config, "Movies - Heat") == :error
    end

    @tag :tmp_dir
    test "list_episodic_candidates/1 lists unclaimed folders with videos", %{tmp_dir: tmp_dir} do
      # Start from one copy of each config, rather than the seeded ones
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_path_layout)
      config_fixture(:episodic_video_extensions)

      for {folder, file} <- [
            {"Claimed/Season 1", "Claimed.S01E01.mkv"},
            {"The Wire/Season 2", "The.Wire.S02E01.mkv"},
            {"Ozark/Season 1", "Ozark.S01E01.mkv"},
            {"Extras/Season 1", "notes.txt"},
            {"Loose", "Loose.S01E01.mkv"}
          ] do
        File.mkdir_p!(Elixir.Path.join(tmp_dir, folder))
        File.write!(Elixir.Path.join([tmp_dir, folder, file]), "")
      end

      File.write!(Elixir.Path.join(tmp_dir, "readme.mkv"), "")

      path = path_fixture(%{name: tmp_dir})
      episodic = episodic_fixture(%{title: "Claimed"})
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      # An Episodic on another Path doesn't claim this Path's folder
      other = episodic_fixture(%{title: "Ozark"})
      {:ok, _} = Episodical.Model.update_episodic(other, %{"path_id" => path_fixture().id})

      assert Local.list_episodic_candidates(path) ==
               {:ok,
                [
                  %{folder: "Ozark", title: "Ozark"},
                  %{folder: "The Wire", title: "The Wire"}
                ]}
    end

    @tag :tmp_dir
    test "list_episodic_candidates/1 reads titles with the configured layout", %{tmp_dir: tmp_dir} do
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_path_layout, %{value: ":lower_snake_word_title/:files"})
      config_fixture(:episodic_video_extensions)

      File.mkdir_p!(Elixir.Path.join(tmp_dir, "the_wire"))
      File.write!(Elixir.Path.join([tmp_dir, "the_wire", "The.Wire.S01E01.mp4"]), "")
      # Doesn't fit the layout, since the title is lowercased
      File.mkdir_p!(Elixir.Path.join(tmp_dir, "Ozark"))
      File.write!(Elixir.Path.join([tmp_dir, "Ozark", "Ozark.S01E01.mp4"]), "")

      path = path_fixture(%{name: tmp_dir})

      assert Local.list_episodic_candidates(path) ==
               {:ok, [%{folder: "the_wire", title: "The Wire"}]}
    end

    @tag :tmp_dir
    test "check_path/1 records the folders found, keeping ignored ones", %{tmp_dir: tmp_dir} do
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_path_layout)
      config_fixture(:episodic_video_extensions)

      season = fn name -> Elixir.Path.join([tmp_dir, name, "Season 1"]) end

      for name <- ["The Wire", "Ozark"] do
        File.mkdir_p!(season.(name))
        File.write!(Elixir.Path.join(season.(name), "#{name}.S01E01.mkv"), "")
      end

      path = path_fixture(%{name: tmp_dir})

      assert Local.check_path(path) == {:ok, 2}

      assert DateTime.compare(Local.get_path!(path.id).last_checked_at, path.last_checked_at) ==
               :gt

      assert %{candidates: [ozark, wire], ignored: []} = Local.list_path_folders(path)
      assert {ozark.name, ozark.title, wire.name} == {"Ozark", "Ozark", "The Wire"}
      {:ok, _} = Local.set_path_folder_ignored(wire, true)

      # Ozark leaves the disk and Fargo arrives. The Wire stays ignored.
      File.rm_rf!(Elixir.Path.join(tmp_dir, "Ozark"))
      File.mkdir_p!(season.("Fargo"))
      File.write!(Elixir.Path.join(season.("Fargo"), "Fargo.S01E01.mkv"), "")

      assert Local.check_path(path) == {:ok, 1}
      assert %{candidates: [fargo], ignored: [ignored]} = Local.list_path_folders(path)
      assert fargo.name == "Fargo"
      assert {ignored.id, ignored.first_seen_at} == {wire.id, wire.first_seen_at}

      # Shown again, it's the same folder, first seen on the first check
      {:ok, _} = Local.set_path_folder_ignored(ignored, false)
      assert Local.check_path(path) == {:ok, 2}
      assert %{candidates: [^fargo, again], ignored: []} = Local.list_path_folders(path)

      assert {again.id, again.first_seen_at, again.is_ignored} ==
               {wire.id, wire.first_seen_at, false}

      # An Episodic for a folder hides it before the next check
      episodic = episodic_fixture(%{title: "Fargo"})
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      assert %{candidates: [%{name: "The Wire"}]} = Local.list_path_folders(path)
    end

    test "check_path/1 leaves the recorded folders when the Path can't be read" do
      path = path_fixture(%{name: "/does/not/exist"})
      assert Local.check_path(path) == {:error, "Path is not a valid location."}
      assert Local.get_path!(path.id).last_checked_at == path.last_checked_at
    end

    test "list_episodic_candidates/1 reports a missing location" do
      path = path_fixture(%{name: "/does/not/exist"})
      assert Local.list_episodic_candidates(path) == {:error, "Path is not a valid location."}
    end
  end

  describe "files" do
    alias Episodical.Local.File

    import Episodical.LocalFixtures
    import Episodical.ModelFixtures

    @invalid_attrs %{name: nil, last_checked_at: nil}

    test "list_files/0 returns all files" do
      file = file_fixture()
      assert Local.list_files() == [file]
    end

    test "get_file!/1 returns the file with given id" do
      file = file_fixture()

      assert Local.get_file!(file.id) |> Episodical.Repo.preload([:episodic, :episode, :path]) ==
               file
    end

    test "create_file/1 with valid data creates a file" do
      valid_attrs = %{name: "some name", last_checked_at: ~U[2025-02-07 22:58:00.000000Z]}

      assert {:ok, %File{} = file} = Local.create_file(valid_attrs)
      assert file.name == "some name"
      assert file.last_checked_at == ~U[2025-02-07 22:58:00.000000Z]
    end

    test "get_or_insert_file/1 preserves the original inserted_at on conflict" do
      episode = episode_fixture()

      {:ok, file} = Local.get_or_insert_file(%{"name" => "rescan-name.mkv", "episode" => episode})

      file
      |> Ecto.Changeset.change(inserted_at: ~U[2025-01-01 00:00:00Z])
      |> Episodical.Repo.update!()

      {:ok, _} =
        Local.get_or_insert_file(%{
          "name" => "rescan-name.mkv",
          "episode" => episode,
          "last_checked_at" => DateTime.now!("Etc/UTC")
        })

      assert [reloaded] = Local.list_files()
      assert reloaded.id == file.id
      assert reloaded.inserted_at == ~U[2025-01-01 00:00:00Z]
    end

    test "get_or_insert_file/1 keeps a row per episode for the same file" do
      first = episode_fixture(%{index: 1})
      second = episode_fixture(%{index: 2})

      for episode <- [first, second, first] do
        {:ok, _} =
          Local.get_or_insert_file(%{"name" => "Show.S01E01E02.mkv", "episode" => episode})
      end

      files = Local.list_files()
      assert length(files) == 2
      assert files |> Enum.map(& &1.episode_id) |> Enum.sort() == Enum.sort([first.id, second.id])
    end

    test "create_file/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Local.create_file(@invalid_attrs)
    end

    test "update_file/2 with valid data updates the file" do
      episode = episode_fixture()
      file = file_fixture()

      update_attrs = %{
        name: "some updated name",
        last_checked_at: ~U[2025-02-08 22:58:00.000000Z],
        episode: episode,
        path: file.path
      }

      assert {:ok, %File{} = file} = Local.update_file(file, update_attrs)
      assert file.name == "some updated name"
      assert file.last_checked_at == ~U[2025-02-08 22:58:00.000000Z]
    end

    test "update_file/2 with invalid data returns error changeset" do
      file = file_fixture()
      assert {:error, %Ecto.Changeset{}} = Local.update_file(file, @invalid_attrs)

      new_file = Local.get_file!(file.id) |> Episodical.Repo.preload([:episodic, :episode, :path])
      assert file == new_file
    end

    test "delete_file/1 deletes the file" do
      file = file_fixture()
      assert {:ok, %File{}} = Local.delete_file(file)
      assert_raise Ecto.NoResultsError, fn -> Local.get_file!(file.id) end
    end

    test "change_file/1 returns a file changeset" do
      file = file_fixture()
      assert %Ecto.Changeset{} = Local.change_file(file)
    end
  end

  describe "discover_files/1" do
    import Episodical.LocalFixtures
    import Episodical.ModelFixtures

    setup do
      # Start from a known config state so this test does not depend on seeded values.
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_video_extensions)

      config_fixture(:episodic_path_layout, %{
        value: ":upper_word_title/:upper_word_season/:files"
      })

      config_fixture(:episodic_filename_pattern, %{
        value: ".+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)"
      })

      :ok
    end

    test "finds files matching an episodic's path and links them to episodes" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      # Associate the path the same way the web form does (via path_id)
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})
      episode_fixture(%{season: 2, index: 1, episodic_id: episodic.id})

      # Preload episodes after creation; Repo.preload skips associations that are
      # already loaded onto the struct.
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # Tests log at :warning; let the :info scan message through for this test
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, count} = Local.discover_files(episodic)
          assert count == 3
        end)

      assert log =~ ~s(Scanning test/test_data/ for "Episodic")
      assert log =~ ~S|folders matching ^Episodic$ / ^Season \d+$ / ^(.+)$|
      assert log =~ ~S|files matching .+\.S(?<season>\d+)E(?<episode>\d+)\.([a-z0-9]+)|

      files = Local.list_files()
      assert length(files) == 3
      assert Enum.all?(files, &(&1.episodic_id == episodic.id))
      assert Enum.all?(files, &(&1.episode_id != nil))
    end

    test "matches the filename pattern against file names, not full paths" do
      # Anchored to the start of the name, which a full path would never match
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_path_layout)
      config_fixture(:episodic_video_extensions)

      config_fixture(:episodic_filename_pattern, %{
        value: "^Episodic\\.S(?<season>\\d+)E(?<episode>\\d+)\\.(mkv|avi)$"
      })

      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})
      episode_fixture(%{season: 2, index: 1, episodic_id: episodic.id})

      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      assert {:ok, 3} = Local.discover_files(episodic)

      # The stored names are still the full paths
      assert Enum.all?(Local.list_files(), &String.starts_with?(&1.name, "test/test_data/"))
    end

    test "reports files that match but can't be saved, instead of counting them" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})

      # Episodes whose ids don't exist in the database make every save fail
      # after the match, the way a real problem would
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])
      missing_episodes = Enum.map(episodic.episodes, &%{&1 | id: Ecto.UUID.generate()})
      episodic = %{episodic | episodes: missing_episodes}

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "0 matched file(s) saved, but 1 couldn't be saved"
      assert reason =~ "Episodic.S01E01.mkv"
      assert [] = Local.list_files()
    end

    @tag :tmp_dir
    test "links a file covering several episodes to each of them", %{tmp_dir: tmp_dir} do
      Episodical.Repo.delete_all(Episodical.Model.Config)
      config_fixture(:episodic_path_layout)
      config_fixture(:episodic_video_extensions)

      config_fixture(:episodic_filename_pattern, %{
        value: ".+\\.S(?<season>\\d+)(?<episode>(?:E\\d+)+)\\.([a-z0-9]+)"
      })

      season = Elixir.Path.join([tmp_dir, "Show", "Season 1"])
      File.mkdir_p!(season)
      File.write!(Elixir.Path.join(season, "Show.S01E01E02.mkv"), "")
      File.write!(Elixir.Path.join(season, "Show.S01E03.mkv"), "")

      path = path_fixture(%{name: tmp_dir})
      episodic = episodic_fixture(%{title: "Show"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      episodes =
        for index <- 1..3,
            do: episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})

      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # Two files found, covering three episodes
      assert {:ok, 2} = Local.discover_files(episodic)

      linked =
        Map.new(Local.list_files(), &{&1.episode_id, Elixir.Path.basename(&1.name)})

      assert linked == %{
               Enum.at(episodes, 0).id => "Show.S01E01E02.mkv",
               Enum.at(episodes, 1).id => "Show.S01E01E02.mkv",
               Enum.at(episodes, 2).id => "Show.S01E03.mkv"
             }
    end

    @tag :tmp_dir
    test "scans only files with an extension in episodic_video_extensions", %{tmp_dir: tmp_dir} do
      season = Elixir.Path.join([tmp_dir, "Show", "Season 1"])
      File.mkdir_p!(season)
      File.write!(Elixir.Path.join(season, "Show.S01E01.mkv"), "")
      File.write!(Elixir.Path.join(season, "Show.S01E02.mp4"), "")
      File.write!(Elixir.Path.join(season, "Show.S01E03.strm"), "")

      path = path_fixture(%{name: tmp_dir})
      episodic = episodic_fixture(%{title: "Show"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      for index <- 1..3, do: episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # .strm isn't in the default list, and .mkv is dropped from it
      {:ok, _} =
        Episodical.Model.get_config_by_name!("episodic_video_extensions")
        |> Episodical.Model.update_config(%{value: "mp4, .STRM"})

      assert {:ok, 2} = Local.discover_files(episodic)

      assert Enum.map(Local.list_files(), &Elixir.Path.basename(&1.name)) |> Enum.sort() ==
               ["Show.S01E02.mp4", "Show.S01E03.strm"]
    end

    test "returns an error when the video extensions configuration lists none" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # The Config page rejects this, but the row can still be edited directly
      Episodical.Model.get_config_by_name!("episodic_video_extensions")
      |> Ecto.Changeset.change(value: " , ")
      |> Episodical.Repo.update!()

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "Invalid episodic_video_extensions configuration"
    end

    test "returns an error when the episodic has no path associated" do
      episodic = episodic_fixture()

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "not associated with a path"
    end

    test "returns an error when the path location does not exist" do
      path = path_fixture(%{name: "test/does_not_exist/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episodic = Episodical.Repo.preload(episodic, :path)

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "Path is not a valid location."
    end

    test "returns an error when the path layout configuration is not a valid regex" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      config = Episodical.Model.get_config_by_name!("episodic_path_layout")
      {:ok, _config} = Episodical.Model.update_config(config, %{value: "(["})

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "episodic_path_layout"
    end

    test "returns an error when the filename pattern configuration is not a valid regex" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # The Config page rejects this now, but an older install may still have it
      Episodical.Model.get_config_by_name!("episodic_filename_pattern")
      |> Ecto.Changeset.change(value: "([")
      |> Episodical.Repo.update!()

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "episodic_filename_pattern"
    end

    test "returns an error when the filename pattern has no named groups" do
      path = path_fixture(%{name: "test/test_data/"})
      episodic = episodic_fixture(%{title: "Episodic"})

      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})
      episodic = Episodical.Repo.preload(episodic, [:episodes, :path])

      # The original default pattern, which still exists on older installs
      Episodical.Model.get_config_by_name!("episodic_filename_pattern")
      |> Ecto.Changeset.change(value: ".+\\.S(\\d+)E(\\d+)\\.([a-z0-9]+)")
      |> Episodical.Repo.update!()

      assert {:error, reason} = Local.discover_files(episodic)
      assert reason =~ "must have named episode and season group(s)"
    end
  end
end
