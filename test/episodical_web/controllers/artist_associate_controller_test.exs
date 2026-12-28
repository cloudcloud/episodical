defmodule EpisodicalWeb.ArtistAssociateControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.ExternalFixtures
  import Episodical.ModelFixtures

  @api "https://musicbrainz.org/ws/2"
  @mbid "a74b1b7f-71a5-4011-9441-d0b5e4122711"

  setup do
    provider =
      provider_fixture(%{
        name: "MusicBrainz",
        model_type: :artist,
        service_type: "musicbrainz",
        access_key: nil
      })

    %{provider: provider, artist: artist_fixture(%{name: "Radiohead", formed_year: 1985})}
  end

  describe "show" do
    test "lists the matches for the artist's name and year",
         %{conn: conn, provider: provider, artist: artist} do
      stub_search("Radiohead", [
        %{
          "id" => @mbid,
          "name" => "Radiohead",
          "type" => "Group",
          "area" => %{"name" => "United Kingdom"},
          "life-span" => %{"begin" => "1985"}
        },
        %{"id" => "other", "name" => "Radiohead Covers", "life-span" => %{"begin" => "2010"}}
      ])

      response = conn |> get(~p"/artists/#{artist}/associate/#{provider}") |> html_response(200)

      assert response =~ "Group · United Kingdom"
      assert response =~ ~s(value="#{@mbid}")
      refute response =~ "Radiohead Covers"
    end

    test "searches every year when the year is blank",
         %{conn: conn, provider: provider, artist: artist} do
      stub_search("Radiohead", [
        %{"id" => "other", "name" => "Radiohead Covers", "life-span" => %{"begin" => "2010"}}
      ])

      search = %{query: "Radiohead", year: ""}

      response =
        conn
        |> get(~p"/artists/#{artist}/associate/#{provider}?#{search}")
        |> html_response(200)

      assert response =~ "Radiohead Covers"
    end

    test "offers another search and the artist ID when nothing matches",
         %{conn: conn, provider: provider, artist: artist} do
      stub_search("Radiohead", [])

      response = conn |> get(~p"/artists/#{artist}/associate/#{provider}") |> html_response(200)

      assert response =~ "No artists matched"
      assert response =~ "Search again"
      assert response =~ ~s(name="external_id")
    end

    test "redirects with a flash for a provider that isn't MusicBrainz",
         %{conn: conn, artist: artist} do
      provider = provider_fixture(%{model_type: :artist, service_type: "discogs"})

      conn = get(conn, ~p"/artists/#{artist}/associate/#{provider}")

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "not supported"
    end
  end

  describe "create" do
    test "links a chosen result", %{conn: conn, provider: provider, artist: artist} do
      Episodical.JobHelpers.stub_artist(@mbid)

      conn =
        post(conn, ~p"/artists/#{artist}/associate", %{
          provider_id: provider.id,
          external_id: @mbid
        })

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      artist = Episodical.Model.get_artist!(artist.id)
      assert {artist.provider_id, artist.external_id} == {provider.id, @mbid}
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)
    end

    test "checks an ID entered by hand with the provider, then links it",
         %{conn: conn, provider: provider, artist: artist} do
      Episodical.JobHelpers.stub_artist(@mbid)

      RequestStub.set_response(
        :get,
        "#{@api}/artist/#{@mbid}?fmt=json",
        {:ok, %{status_code: 200, body: Jason.encode!(%{"id" => @mbid, "name" => "Radiohead"})}}
      )

      conn =
        post(conn, ~p"/artists/#{artist}/associate", %{
          provider_id: provider.id,
          external_id: " #{String.upcase(@mbid)} ",
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/artists/#{artist}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Linked to \"Radiohead\""
      assert Episodical.Model.get_artist!(artist.id).external_id == @mbid
      assert Episodical.JobHelpers.wait_for_artist_update(artist.id)
    end

    test "rejects an ID that isn't an MBID", %{conn: conn, provider: provider, artist: artist} do
      conn =
        post(conn, ~p"/artists/#{artist}/associate", %{
          provider_id: provider.id,
          external_id: "radiohead",
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/artists/#{artist}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "artist ID looks like"
      assert Episodical.Model.get_artist!(artist.id).provider_id == nil
    end

    test "rejects an ID MusicBrainz doesn't know",
         %{conn: conn, provider: provider, artist: artist} do
      unknown = Ecto.UUID.generate()

      RequestStub.set_response(
        :get,
        "#{@api}/artist/#{unknown}?fmt=json",
        {:ok, %{status_code: 404, body: "{}"}}
      )

      conn =
        post(conn, ~p"/artists/#{artist}/associate", %{
          provider_id: provider.id,
          external_id: unknown,
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/artists/#{artist}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "no artist with ID"
      assert Episodical.Model.get_artist!(artist.id).provider_id == nil
    end
  end

  defp stub_search(name, artists) do
    query = URI.encode_query([{"query", ~s(artist:"#{name}")}, {"fmt", "json"}, {"limit", 10}])

    RequestStub.set_response(
      :get,
      "#{@api}/artist?#{query}",
      {:ok, %{status_code: 200, body: Jason.encode!(%{"artists" => artists})}}
    )
  end
end
