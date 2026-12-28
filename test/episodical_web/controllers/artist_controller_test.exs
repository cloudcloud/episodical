defmodule EpisodicalWeb.ArtistControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.ExternalFixtures
  import Episodical.LocalFixtures
  import Episodical.ModelFixtures

  # Last checked at is set by the app, so it isn't needed to create an Artist
  @create_attrs %{
    name: "some name",
    formed_year: 42,
    base_location: "some base_location",
    should_auto_check: true
  }
  @update_attrs %{
    name: "some updated name",
    formed_year: 43,
    base_location: "some updated base_location",
    last_checked_at: ~U[2025-02-08 22:58:00.000000Z],
    should_auto_check: false
  }
  @invalid_attrs %{
    name: nil,
    formed_year: nil,
    base_location: nil,
    last_checked_at: nil,
    should_auto_check: nil
  }

  describe "index" do
    test "lists all artists", %{conn: conn} do
      conn = get(conn, ~p"/artists")
      response = html_response(conn, 200)
      assert response =~ "Listing Artists"
      # Pressing n opens the New Artist page
      assert response =~ ~r/<a[^>]*href="\/artists\/new"[^>]*aria-keyshortcuts="n"/
    end
  end

  describe "new artist" do
    test "renders form", %{conn: conn} do
      conn = get(conn, ~p"/artists/new")
      response = html_response(conn, 200)
      assert response =~ "New Artist"
      assert response =~ ~r/<input[^>]*name="artist\[name\]"[^>]*autofocus/
      refute response =~ "artist[last_checked_at]"
    end

    test "selects the only Path by default", %{conn: conn} do
      path = path_fixture()

      response = conn |> get(~p"/artists/new") |> html_response(200)

      assert response =~ ~s(name="artist[path_id]")
      assert selected?(response, path.id)
    end

    test "doesn't choose when there are several Paths", %{conn: conn} do
      paths = [path_fixture(%{name: "/one"}), path_fixture(%{name: "/two"})]

      response = conn |> get(~p"/artists/new") |> html_response(200)

      for path <- paths do
        assert response =~ ~s(value="#{path.id}")
        refute selected?(response, path.id)
      end
    end

    test "prefills the Path from the query", %{conn: conn} do
      [other, chosen] = [path_fixture(%{name: "/one"}), path_fixture(%{name: "/two"})]

      response = conn |> get(~p"/artists/new?#{%{path_id: chosen.id}}") |> html_response(200)

      assert selected?(response, chosen.id)
      refute selected?(response, other.id)
    end
  end

  describe "create artist" do
    test "redirects to show when data is valid", %{conn: conn} do
      conn = post(conn, ~p"/artists", artist: @create_attrs)

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/artists/#{id}"

      conn = get(conn, ~p"/artists/#{id}")
      response = html_response(conn, 200)
      assert response =~ "Artist #{id}"
      assert response =~ "No albums loaded yet"
      refute response =~ "/refresh"
    end

    test "renders errors when data is invalid", %{conn: conn} do
      conn = post(conn, ~p"/artists", artist: @invalid_attrs)
      assert html_response(conn, 200) =~ "New Artist"
    end
  end

  describe "create artist with a provider" do
    # Every install has MusicBrainz as an artist provider
    setup do
      assert [%{name: "MusicBrainz", service_type: "musicbrainz"} = provider] =
               Episodical.External.list_providers_by_type("artist")

      %{provider: provider}
    end

    test "offers the built-in MusicBrainz provider by default", %{conn: conn, provider: provider} do
      response = conn |> get(~p"/artists/new") |> html_response(200)

      assert response =~ ~s(name="artist[provider_id]")
      assert selected?(response, provider.id)
    end

    test "links the one result that formed in the Artist's year",
         %{conn: conn, provider: provider} do
      stub_search("Radiohead", [
        %{"id" => "mb-1", "name" => "Radiohead", "life-span" => %{"begin" => "1985"}},
        %{"id" => "mb-2", "name" => "Radiohead Tribute", "life-span" => %{"begin" => "2001"}},
        %{"id" => "mb-3", "name" => "DJ Radiohead"}
      ])

      Episodical.JobHelpers.stub_artist("mb-1")

      conn = post(conn, ~p"/artists", artist: create_with(provider, "Radiohead", 1985))

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/artists/#{id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "matched to \"Radiohead\""

      artist = Episodical.Model.get_artist!(id)
      assert artist.provider_id == provider.id
      assert artist.external_id == "mb-1"

      # Linking the match loads its albums in the background
      assert Episodical.JobHelpers.wait_for_artist_update(id)

      response = build_conn() |> get(~p"/artists/#{id}") |> html_response(200)
      assert response =~ "First Album"
      assert response =~ "1995 · 2 songs"
      assert response =~ "Opener"
      assert response =~ "4:05"
    end

    test "goes to the selection page when several formed that year",
         %{conn: conn, provider: provider} do
      stub_search("Low", [
        %{"id" => "mb-1", "name" => "Low", "life-span" => %{"begin" => "1993-11"}},
        %{"id" => "mb-2", "name" => "Low", "life-span" => %{"begin" => "1993"}}
      ])

      conn = post(conn, ~p"/artists", artist: create_with(provider, "Low", 1993))

      [artist] = Enum.filter(Episodical.Model.list_artists(), &(&1.name == "Low"))
      assert redirected_to(conn) == ~p"/artists/#{artist}/associate/#{provider}"
      # Nothing is linked until a result is chosen
      assert artist.provider_id == nil
    end

    test "goes to the selection page when nothing formed that year",
         %{conn: conn, provider: provider} do
      stub_search("Wrong Year", [
        %{"id" => "mb-1", "name" => "Wrong Year", "life-span" => %{"begin" => "1990"}}
      ])

      conn = post(conn, ~p"/artists", artist: create_with(provider, "Wrong Year", 2000))

      [artist] = Enum.filter(Episodical.Model.list_artists(), &(&1.name == "Wrong Year"))
      assert redirected_to(conn) == ~p"/artists/#{artist}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "found no matching artist"
      assert artist.provider_id == nil
    end

    test "still creates the artist when the search fails", %{conn: conn, provider: provider} do
      RequestStub.set_response(
        :get,
        search_url("Failed Search"),
        {:ok, %{status_code: 500, body: ""}}
      )

      conn = post(conn, ~p"/artists", artist: create_with(provider, "Failed Search", 2000))

      assert %{id: id} = redirected_params(conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "couldn't be matched"
      assert Episodical.Model.get_artist!(id).provider_id == nil
    end

    test "shows the linked provider", %{conn: conn, provider: provider} do
      artist = artist_fixture()
      Episodical.JobHelpers.stub_artist("mb-show")
      {:ok, artist} = Episodical.Model.associate_artist_provider(artist, provider, "mb-show")
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)

      response = conn |> get(~p"/artists/#{artist}") |> html_response(200)

      assert response =~ "MusicBrainz - mb-show"
      assert response =~ ~s(href="/artists/#{artist.id}/refresh")
    end

    @tag :tmp_dir
    test "shows which songs have files", %{conn: conn, provider: provider, tmp_dir: tmp_dir} do
      album_dir = Path.join([tmp_dir, "Some Name", "First Album"])
      File.mkdir_p!(album_dir)
      File.write!(Path.join(album_dir, "01 - Opener.flac"), "")
      path = path_fixture(%{name: tmp_dir})

      artist = artist_fixture(%{path_id: path.id})
      Episodical.JobHelpers.stub_artist("mb-files")
      {:ok, artist} = Episodical.Model.associate_artist_provider(artist, provider, "mb-files")
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)

      response = conn |> get(~p"/artists/#{artist}") |> html_response(200)

      assert response =~ ~r/2 songs\s*<span>\s*· 1 with files/
      assert response =~ "File: 01 - Opener.flac"
    end

    test "lists additional albums to include, and includes one", %{conn: conn, provider: provider} do
      artist = artist_fixture()
      Episodical.JobHelpers.stub_artist("mb-more")

      {:ok, artist} =
        Episodical.Model.update_artist(artist, %{
          "provider_id" => provider.id,
          "external_id" => "mb-more"
        })

      {:ok, _} =
        Episodical.Model.store_artist_discography(artist, %{
          "albums" => [
            %{
              "id" => "rg-live",
              "title" => "Live in Duluth",
              "album_type" => "Album · Live",
              "default_included" => false
            }
          ]
        })

      [live] = Episodical.Repo.preload(artist, :albums).albums

      response = conn |> get(~p"/artists/#{artist}") |> html_response(200)
      assert response =~ "Additional albums"
      assert response =~ "Live in Duluth"
      assert response =~ ~s(href="/artists/#{artist.id}/albums/#{live.id}/include")

      conn = post(build_conn(), ~p"/artists/#{artist}/albums/#{live}/include")

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Including Live in Duluth"
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)

      response = build_conn() |> get(~p"/artists/#{artist}") |> html_response(200)
      refute response =~ "Additional albums"
      assert response =~ "Album · Live · Unknown year · 0 songs"
      assert response =~ "Remove"

      conn = delete(build_conn(), ~p"/artists/#{artist}/albums/#{live}/include")

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      refute Episodical.Model.get_artist_album!(artist.id, live.id).is_included
    end

    test "refresh reloads the albums", %{conn: conn, provider: provider} do
      artist = artist_fixture()
      Episodical.JobHelpers.stub_artist("mb-refresh")

      {:ok, artist} =
        Episodical.Model.update_artist(artist, %{
          "provider_id" => provider.id,
          "external_id" => "mb-refresh"
        })

      conn = get(conn, ~p"/artists/#{artist}/refresh")

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Refresh started"
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)

      assert [%{title: "First Album"}] =
               Episodical.Repo.preload(artist, :albums, force: true).albums
    end
  end

  defp create_with(provider, name, year),
    do: %{@create_attrs | name: name, formed_year: year} |> Map.put(:provider_id, provider.id)

  defp search_url(name) do
    query = URI.encode_query([{"query", ~s(artist:"#{name}")}, {"fmt", "json"}, {"limit", 10}])
    "https://musicbrainz.org/ws/2/artist?#{query}"
  end

  defp stub_search(name, artists) do
    RequestStub.set_response(
      :get,
      search_url(name),
      {:ok, %{status_code: 200, body: Jason.encode!(%{"artists" => artists})}}
    )
  end

  describe "edit artist" do
    setup [:create_artist]

    test "renders form for editing chosen artist", %{conn: conn, artist: artist} do
      conn = get(conn, ~p"/artists/#{artist}/edit")
      assert html_response(conn, 200) =~ "Edit Artist"
    end
  end

  describe "update artist" do
    setup [:create_artist]

    test "redirects when data is valid", %{conn: conn, artist: artist} do
      conn = put(conn, ~p"/artists/#{artist}", artist: @update_attrs)
      assert redirected_to(conn) == ~p"/artists/#{artist}"

      conn = get(conn, ~p"/artists/#{artist}")
      assert html_response(conn, 200) =~ "some updated name"
    end

    test "renders errors when data is invalid", %{conn: conn, artist: artist} do
      conn = put(conn, ~p"/artists/#{artist}", artist: @invalid_attrs)
      assert html_response(conn, 200) =~ "Edit Artist"
    end
  end

  describe "delete artist" do
    setup [:create_artist]

    test "deletes chosen artist", %{conn: conn, artist: artist} do
      conn = delete(conn, ~p"/artists/#{artist}")
      assert redirected_to(conn) == ~p"/artists"

      assert_error_sent 404, fn ->
        get(conn, ~p"/artists/#{artist}")
      end
    end
  end

  describe "path association" do
    setup [:create_artist]

    test "create associates the chosen path and shows it", %{conn: conn} do
      path = path_fixture(%{name: "/media/music"})
      conn = post(conn, ~p"/artists", artist: Map.put(@create_attrs, :path_id, path.id))

      assert %{id: id} = redirected_params(conn)
      assert Episodical.Model.get_artist!(id).path_id == path.id

      response = build_conn() |> get(~p"/artists/#{id}") |> html_response(200)
      assert response =~ ~s(href="/paths/#{path.id}")
      assert response =~ "/media/music"
    end

    test "create with an unknown path renders an error", %{conn: conn} do
      conn =
        post(conn, ~p"/artists", artist: Map.put(@create_attrs, :path_id, Ecto.UUID.generate()))

      response = html_response(conn, 200)
      assert response =~ "New Artist"
      assert response =~ "does not exist"
    end

    test "edit form preselects the current path", %{conn: conn, artist: artist} do
      path = path_fixture(%{name: "/media/music"})
      {:ok, artist} = Episodical.Model.update_artist(artist, %{"path_id" => path.id})

      response = conn |> get(~p"/artists/#{artist}/edit") |> html_response(200)

      assert response =~ "No path"
      assert selected?(response, path.id)
    end

    test "update associates and detaches a path", %{conn: conn, artist: artist} do
      path = path_fixture()

      conn = put(conn, ~p"/artists/#{artist}", artist: %{path_id: path.id})
      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Episodical.Model.get_artist!(artist.id).path_id == path.id

      conn = put(build_conn(), ~p"/artists/#{artist}", artist: %{path_id: ""})
      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Episodical.Model.get_artist!(artist.id).path_id == nil
    end
  end

  defp selected?(response, id),
    do: response =~ ~r/<option[^>]*(selected[^>]*value="#{id}"|value="#{id}"[^>]*selected)/

  defp create_artist(_) do
    artist = artist_fixture()
    %{artist: artist}
  end
end
