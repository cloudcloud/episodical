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

  describe "requests" do
    test "are retried while MusicBrainz is slow or busy", %{provider: provider} do
      stub_response(
        "#{@api}/artist/busy?fmt=json",
        {:sequence,
         [
           {:error, %HTTPoison.Error{reason: :timeout}},
           {:ok, %{status_code: 503, body: ""}},
           {:ok, %{status_code: 200, body: Jason.encode!(%{"name" => "Busy"})}}
         ]}
      )

      assert {:ok, "Busy"} = MusicBrainz.get_artist_name(provider, "busy")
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
    test "lists every album and EP across pages, including the studio ones by default",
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
          group("rg-live", "Live at Somewhere", "1995", ["Live", "Compilation"]),
          %{group("rg-drill", "Drill", "1992-05") | "primary-type" => "EP"},
          %{group("rg-creep", "Creep", "1992") | "primary-type" => "Single"}
        ]
      })

      stub_get(groups_url(1), %{
        "release-group-count" => 101,
        "release-groups" => [group("rg-kid", "Kid A", "")]
      })

      assert {:ok, artist} = MusicBrainz.get_artist(provider, @artist_id)

      assert %{
               "id" => @artist_id,
               "name" => "Radiohead",
               "formed_year" => 1985,
               "base_location" => "United Kingdom"
             } = artist

      # Songs load separately, and singles aren't albums; a partial date is
      # the start of its month or year
      assert artist["albums"] == [
               %{
                 "id" => "rg-bends",
                 "title" => "The Bends",
                 "released_at" => ~D[1995-03-13],
                 "album_type" => "Album",
                 "default_included" => true
               },
               %{
                 "id" => "rg-live",
                 "title" => "Live at Somewhere",
                 "released_at" => ~D[1995-01-01],
                 "album_type" => "Album · Live · Compilation",
                 "default_included" => false
               },
               %{
                 "id" => "rg-drill",
                 "title" => "Drill",
                 "released_at" => ~D[1992-05-01],
                 "album_type" => "EP",
                 "default_included" => true
               },
               %{
                 "id" => "rg-kid",
                 "title" => "Kid A",
                 "released_at" => nil,
                 "album_type" => "Album",
                 "default_included" => true
               }
             ]
    end

    test "returns an error when the artist can't be read", %{provider: provider} do
      stub_response("#{@api}/artist/#{@artist_id}?fmt=json", {:ok, %{status_code: 404, body: ""}})

      assert {:error, :not_found} = MusicBrainz.get_artist(provider, @artist_id)
    end
  end

  describe "get_album_songs/2" do
    test "takes the songs of the earliest official release, numbered across discs",
         %{provider: provider} do
      stub_get(releases_url("rg-bends"), %{
        "releases" => [
          release("2008", [["Planet Telex (remaster)"]]),
          # The same date as the earliest, but a longer edition
          release("1995-03-13", [["Planet Telex", "The Bends"], ["Bonus"]]),
          release("1995-03-13", [["Planet Telex"], ["The Bends"]]),
          release(nil, [["Undated"]])
        ]
      })

      assert {:ok,
              [
                %{
                  "id" => "rec-Planet Telex",
                  "title" => "Planet Telex",
                  "track_index" => 1,
                  "length_seconds" => 200
                },
                %{"title" => "The Bends", "track_index" => 2}
              ]} = MusicBrainz.get_album_songs(provider, "rg-bends")
    end

    test "returns :error when the songs can't be loaded", %{provider: provider} do
      stub_response(releases_url("rg-none"), {:ok, %{status_code: 503, body: ""}})
      assert :error = MusicBrainz.get_album_songs(provider, "rg-none")

      stub_get(releases_url("rg-empty"), %{"releases" => []})
      stub_get(any_releases_url("rg-empty"), %{"releases" => []})
      assert :error = MusicBrainz.get_album_songs(provider, "rg-empty")
    end

    test "falls back to other releases when there's no official one", %{provider: provider} do
      stub_get(releases_url("rg-promo"), %{"releases" => []})
      stub_get(any_releases_url("rg-promo"), %{"releases" => [release("1995", [["Shame"]])]})

      assert {:ok, [%{"title" => "Shame"}]} = MusicBrainz.get_album_songs(provider, "rg-promo")
    end
  end

  defp groups_url(page) do
    query =
      URI.encode_query([
        {"artist", @artist_id},
        {"type", "album|ep"},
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

  defp any_releases_url(group_id) do
    query =
      URI.encode_query([
        {"release-group", group_id},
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
