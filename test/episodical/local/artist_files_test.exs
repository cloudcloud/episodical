defmodule Episodical.Local.ArtistFilesTest do
  use Episodical.DataCase

  alias Episodical.Local
  alias Episodical.Model

  import Episodical.LocalFixtures
  import Episodical.ModelFixtures

  @moduletag :capture_log
  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    artist = artist_fixture(%{name: "The Low"})

    {:ok, _} =
      Model.store_artist_discography(artist, %{
        "albums" => [
          album("rg-secret", "Secret Name", [
            {"rec-fly", "Fly", 1},
            {"rec-fly-away", "Fly Away", 2},
            {"rec-soon", "Soon", 3},
            {"rec-home", "Home", 4}
          ]),
          album("rg-trust", "Trust", [{"rec-canada", "Canada", 1}, {"rec-last", "Last Song", 2}])
        ]
      })

    %{artist: artist, music: tmp_dir}
  end

  test "links files to songs by album folder, then title or track number",
       %{artist: artist, music: music} do
    files =
      touch(music, [
        # The Artist's folder matches without "The", case or punctuation
        "low/1999 - Secret Name/01 - Fly Away.flac",
        "low/1999 - Secret Name/02. Fly.MP3",
        # No title in the name, so the track number decides
        "low/1999 - Secret Name/03 track.ogg",
        # A disc and track number isn't read as track 2
        "low/1999 - Secret Name/2-04 Untitled.flac",
        # "Homeward" isn't the song "Home"
        "low/1999 - Secret Name/Homeward.flac",
        "low/1999 - Secret Name/cover.jpg",
        "low/Trust (Remastered)/CD1/Canada.m4a",
        "low/Unknown Album/01 - Canada.flac",
        "Other Artist/Trust/Canada.flac"
      ])

    assert {:ok, 4} = Local.discover_artist_files(load(artist, music))

    assert matched(artist) == [
             {Enum.at(files, 0), "Fly Away"},
             {Enum.at(files, 1), "Fly"},
             {Enum.at(files, 2), "Soon"},
             {Enum.at(files, 6), "Canada"}
           ]

    # A rescan updates the same rows
    assert {:ok, 4} = Local.discover_artist_files(load(artist, music))
    assert Repo.aggregate(Local.File, :count) == 4
  end

  test "uses the Path itself when it's the Artist's folder", %{artist: artist, music: music} do
    [file] = touch(music, ["The Low/Trust/02 Last Song.flac"])

    assert {:ok, 1} = Local.discover_artist_files(load(artist, Path.join(music, "The Low")))
    assert matched(artist) == [{file, "Last Song"}]
  end

  test "reports a Path without a folder for the Artist", %{artist: artist, music: music} do
    touch(music, ["Someone Else/Trust/Canada.flac"])

    assert {:error, "No folder for \"The Low\" in " <> _} =
             Local.discover_artist_files(load(artist, music))
  end

  test "deleting the Artist unlinks its files", %{artist: artist, music: music} do
    touch(music, ["Low/Trust/Canada.flac"])
    assert {:ok, 1} = Local.discover_artist_files(load(artist, music))

    assert {:ok, _} = Model.delete_artist(artist)

    assert [%Local.File{artist_id: nil, song_id: nil}] = Repo.all(Local.File)
  end

  defp load(artist, dir) do
    path = path_fixture(%{name: dir})
    {:ok, artist} = Model.update_artist(artist, %{"path_id" => path.id})
    Repo.preload(artist, [:path, albums: :songs], force: true)
  end

  defp matched(artist) do
    from(f in Local.File,
      join: s in assoc(f, :song),
      where: f.artist_id == ^artist.id,
      order_by: f.name,
      select: {f.name, s.title}
    )
    |> Repo.all()
  end

  defp touch(root, relative_paths) do
    for relative <- relative_paths do
      file = Path.join(root, relative)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, "")
      file
    end
  end

  defp album(id, title, songs) do
    %{
      "id" => id,
      "title" => title,
      "released_at" => nil,
      "songs" =>
        Enum.map(songs, fn {song_id, song_title, index} ->
          %{
            "id" => song_id,
            "title" => song_title,
            "track_index" => index,
            "length_seconds" => nil
          }
        end)
    }
  end
end
