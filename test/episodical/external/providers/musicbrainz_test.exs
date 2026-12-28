defmodule Episodical.External.Provider.MusicBrainzTest do
  use Episodical.DataCase

  alias Episodical.External.Provider.MusicBrainz

  import Episodical.ExternalFixtures

  @api "https://musicbrainz.org/ws/2"
  @artist_id "a74b1b7f-71a5-4011-9441-d0b5e4122711"

  setup do
    %{
      provider:
        provider_fixture(%{
          model_type: :artist,
          service_type: "musicbrainz",
          access_key: nil,
          base_url: "https://musicbrainz.org"
        })
    }
  end

  describe "search_artists/2" do
    test "searches for the name as a phrase, escaping Lucene syntax", %{provider: provider} do
      query =
        URI.encode_query([
          {"query", ~s(artist:"AC\\/DC \\"Live\\"")},
          {"fmt", "json"},
          {"limit", 10}
        ])

      stub_get("#{@api}/artist?#{query}", %{"artists" => [%{"id" => "1", "name" => "AC/DC"}]})

      assert {:ok, [%{"name" => "AC/DC"}]} =
               MusicBrainz.search_artists(provider, ~s(AC/DC "Live"))
    end

    test "returns :error when the search fails", %{provider: provider} do
      query = URI.encode_query([{"query", ~s(artist:"Down")}, {"fmt", "json"}, {"limit", 10}])
      stub_response("#{@api}/artist?#{query}", {:ok, %{status_code: 503, body: ""}})

      assert :error = MusicBrainz.search_artists(provider, "Down")
    end
  end

  describe "get_artist_name/2" do
    test "returns the artist's name", %{provider: provider} do
      stub_get("#{@api}/artist/#{@artist_id}?fmt=json", %{
        "id" => @artist_id,
        "name" => "Radiohead"
      })

      assert {:ok, "Radiohead"} = MusicBrainz.get_artist_name(provider, @artist_id)
    end

    test "returns :error for an unknown artist", %{provider: provider} do
      stub_response("#{@api}/artist/missing?fmt=json", {:ok, %{status_code: 404, body: "{}"}})

      assert :error = MusicBrainz.get_artist_name(provider, "missing")
    end
  end

  describe "get_artist/2" do
    test "loads studio albums across pages, with the earliest official release's tracks",
         %{provider: provider} do
      stub_get("#{@api}/artist/#{@artist_id}?fmt=json", %{
        "id" => @artist_id,
        "name" => "Radiohead",
        "life-span" => %{"begin" => "1985-06"},
        "area" => %{"name" => "United Kingdom"}
      })

      # 101 release groups need a second page
      stub_get(groups_url(0), %{
        "release-group-count" => 101,
        "release-groups" => [
          group("rg-bends", "The Bends", "1995-03-13"),
          group("rg-live", "Live at Somewhere", "1995", ["Live"]),
          %{
            "id" => "rg-single",
            "title" => "Creep",
            "primary-type" => "Single",
            "secondary-types" => []
          }
        ]
      })

      stub_get(groups_url(1), %{
        "release-group-count" => 101,
        "release-groups" => [group("rg-kid", "Kid A", "2000")]
      })

      stub_get(releases_url("rg-bends"), %{
        "releases" => [
          release("2008", [["Planet Telex (remaster)"]]),
          # The same date as the earliest, but a longer edition
          release("1995-03-13", [["Planet Telex", "The Bends"], ["Bonus"]]),
          release("1995-03-13", [["Planet Telex", "The Bends"]]),
          release(nil, [["Undated"]])
        ]
      })

      stub_get(releases_url("rg-kid"), %{
        "releases" => [release("2000-10-02", [["Everything in Its Right Place"], ["Disc Two"]])]
      })

      assert {:ok, artist} = MusicBrainz.get_artist(provider, @artist_id)

      assert %{
               "id" => @artist_id,
               "name" => "Radiohead",
               "formed_year" => 1985,
               "base_location" => "United Kingdom"
             } = artist

      assert [bends, kid_a] = artist["albums"]

      assert %{"id" => "rg-bends", "title" => "The Bends", "released_at" => ~D[1995-03-13]} =
               bends

      assert [
               %{"title" => "Planet Telex", "track_index" => 1, "length_seconds" => 200},
               %{"title" => "The Bends", "track_index" => 2}
             ] = bends["songs"]

      # A partial date is the start of its year, and discs are numbered on
      assert kid_a["released_at"] == ~D[2000-01-01]

      assert Enum.map(kid_a["songs"], &{&1["title"], &1["track_index"]}) ==
               [{"Everything in Its Right Place", 1}, {"Disc Two", 2}]
    end

    test "keeps an album without songs when its tracks can't be loaded", %{provider: provider} do
      stub_get("#{@api}/artist/#{@artist_id}?fmt=json", %{
        "id" => @artist_id,
        "name" => "Radiohead"
      })

      stub_get(groups_url(0), %{
        "release-group-count" => 1,
        "release-groups" => [group("rg-bends", "The Bends", "")]
      })

      stub_response(releases_url("rg-bends"), {:ok, %{status_code: 503, body: ""}})

      assert {:ok, %{"formed_year" => nil, "albums" => [album]}} =
               MusicBrainz.get_artist(provider, @artist_id)

      assert %{"title" => "The Bends", "released_at" => nil, "songs" => []} = album
    end

    test "returns an error when the artist can't be read", %{provider: provider} do
      stub_response("#{@api}/artist/#{@artist_id}?fmt=json", {:ok, %{status_code: 404, body: ""}})

      assert {:error, :not_found} = MusicBrainz.get_artist(provider, @artist_id)
    end
  end

  defp groups_url(page) do
    query =
      URI.encode_query([
        {"artist", @artist_id},
        {"type", "album"},
        {"fmt", "json"},
        {"limit", 100},
        {"offset", page * 100}
      ])

    "#{@api}/release-group?#{query}"
  end

  defp releases_url(group_id) do
    query =
      URI.encode_query([
        {"release-group", group_id},
        {"status", "official"},
        {"inc", "recordings"},
        {"fmt", "json"},
        {"limit", 25}
      ])

    "#{@api}/release?#{query}"
  end

  defp group(id, title, date, secondary \\ []) do
    %{
      "id" => id,
      "title" => title,
      "primary-type" => "Album",
      "secondary-types" => secondary,
      "first-release-date" => date
    }
  end

  # A release whose discs list the given track titles, in reverse disc order
  # to check discs are sorted by position.
  defp release(date, discs) do
    media =
      discs
      |> Enum.with_index(1)
      |> Enum.map(fn {titles, position} ->
        %{
          "position" => position,
          "tracks" =>
            Enum.map(titles, fn title ->
              %{"title" => title, "length" => 199_600, "recording" => %{"id" => "rec-#{title}"}}
            end)
        }
      end)
      |> Enum.reverse()

    %{"id" => "release-#{date}-#{length(discs)}", "date" => date, "media" => media}
  end

  defp stub_get(url, body),
    do: stub_response(url, {:ok, %{status_code: 200, body: Jason.encode!(body)}})

  defp stub_response(url, response), do: RequestStub.set_response(:get, url, response)
end
