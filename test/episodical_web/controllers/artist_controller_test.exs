defmodule EpisodicalWeb.ArtistControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.LocalFixtures
  import Episodical.ModelFixtures

  # Last checked at is set by the app, so it isn't needed to create an Artist
  @create_attrs %{name: "some name", formed_year: 42, base_location: "some base_location", should_auto_check: true}
  @update_attrs %{name: "some updated name", formed_year: 43, base_location: "some updated base_location", last_checked_at: ~U[2025-02-08 22:58:00.000000Z], should_auto_check: false}
  @invalid_attrs %{name: nil, formed_year: nil, base_location: nil, last_checked_at: nil, should_auto_check: nil}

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
      assert html_response(conn, 200) =~ "Artist #{id}"
    end

    test "renders errors when data is invalid", %{conn: conn} do
      conn = post(conn, ~p"/artists", artist: @invalid_attrs)
      assert html_response(conn, 200) =~ "New Artist"
    end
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
