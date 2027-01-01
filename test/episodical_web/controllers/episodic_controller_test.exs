defmodule EpisodicalWeb.EpisodicControllerTest do
  use EpisodicalWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Episodical.Repo
  alias Episodical.Workers.EpisodicalUpdate

  import Episodical.AuditFixtures
  import Episodical.ExternalFixtures
  import Episodical.LocalFixtures
  import Episodical.ModelFixtures

  @create_attrs %{
    status: "some status",
    title: "some title",
    release_year: 42,
    last_checked_at: ~U[2025-02-07 22:58:00.000000Z],
    should_auto_check: true
  }
  @update_attrs %{
    status: "some updated status",
    title: "some updated title",
    release_year: 43,
    last_checked_at: ~U[2025-02-08 22:58:00.000000Z],
    should_auto_check: false
  }
  @invalid_attrs %{
    status: nil,
    title: nil,
    release_year: nil,
    last_checked_at: nil,
    should_auto_check: nil
  }

  describe "index" do
    test "lists all episodics", %{conn: conn} do
      conn = get(conn, ~p"/episodics")
      assert html_response(conn, 200) =~ "Listing Episodics"
    end

    test "pressing n opens the New Episodic page", %{conn: conn} do
      response = conn |> get(~p"/episodics") |> html_response(200)

      assert response =~ ~r/<a[^>]*href="\/episodics\/new"[^>]*aria-keyshortcuts="n"/
    end

    test "fills the Files bar to the share of episodes with a file", %{conn: conn} do
      episodic = episodic_fixture(%{title: "Partly Collected"})

      [first | _] =
        for index <- 1..3,
            do: episode_fixture(%{season: 1, index: index, episodic_id: episodic.id})

      {:ok, _file} =
        Episodical.Local.create_file(%{
          "name" => "Partly.Collected.S01E01.mkv",
          "episodic" => episodic,
          "episode" => first
        })

      response = conn |> get(~p"/episodics") |> html_response(200)

      assert response =~ ~s(title="33%")
      assert response =~ ~s(style="width: 33%")
      assert response =~ ~r/1 \/ 3\s*<\/span>/
    end

    test "sorts by the requested columns", %{conn: conn} do
      episodic_fixture(%{title: "Older", release_year: 1990})
      episodic_fixture(%{title: "Newer", release_year: 2020})

      response =
        conn
        |> get(~p"/episodics?#{%{order_by: ["release_year"], order_directions: ["desc"]}}")
        |> html_response(200)

      assert_in_order(response, ["Newer", "Older"])
      assert response =~ ~s(aria-sort="descending")
    end

    test "header links replace the sort, and shift-click links add to it", %{conn: conn} do
      response =
        conn
        |> get(~p"/episodics?#{%{order_by: ["title"], order_directions: ["asc"]}}")
        |> html_response(200)

      # Title is the primary sort, so a plain click flips it
      flip_title = ~p"/episodics?#{EpisodicalWeb.Sorting.to_params([{"title", :desc}])}"
      assert response =~ ~s(href="#{escape(flip_title)}")

      # Shift-clicking Release Year adds it after Title
      add_year =
        ~p"/episodics?#{EpisodicalWeb.Sorting.to_params([{"title", :asc}, {"release_year", :asc}])}"

      assert response =~ ~s(data-additive-href="#{escape(add_year)}")
    end

    test "remembers the last sort between visits", %{conn: conn} do
      episodic_fixture(%{title: "Older", release_year: 1990})
      episodic_fixture(%{title: "Newer", release_year: 2020})

      conn =
        get(conn, ~p"/episodics?#{%{order_by: ["release_year"], order_directions: ["desc"]}}")

      conn = get(conn, ~p"/episodics")

      assert_in_order(html_response(conn, 200), ["Newer", "Older"])
    end

    test "clearing the sort returns to the default order", %{conn: conn} do
      episodic_fixture(%{title: "Alpha", release_year: 2020})
      episodic_fixture(%{title: "Zulu", release_year: 1990})

      conn = get(conn, ~p"/episodics?#{%{order_by: ["release_year"], order_directions: ["asc"]}}")
      assert html_response(conn, 200) =~ "Clear sort"

      conn = get(conn, ~p"/episodics?reset_sort=1")
      assert redirected_to(conn) == ~p"/episodics"

      response = conn |> get(~p"/episodics") |> html_response(200)
      assert_in_order(response, ["Alpha", "Zulu"])
      refute response =~ "Clear sort"
    end

    test "shows episode and matched file counts", %{conn: conn} do
      episodic = episodic_fixture(%{title: "Counted"})
      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})

      response = conn |> get(~p"/episodics") |> html_response(200)

      assert response =~ ~r/0\s*\/\s*2/
    end

    test "shows auto-check as an icon rather than true or false", %{conn: conn} do
      episodic_fixture(%{title: "Checked", should_auto_check: true})
      episodic_fixture(%{title: "Unchecked", should_auto_check: false})

      response = conn |> get(~p"/episodics") |> html_response(200)

      assert response =~ ~s(title="Auto-check on")
      assert response =~ ~s(title="Auto-check off")
      refute response =~ ~r/>\s*(true|false)\s*</
    end

    test "has a working delete link", %{conn: conn} do
      episodic = episodic_fixture()

      response = conn |> get(~p"/episodics") |> html_response(200)

      assert response =~ ~s(data-method="delete")
      assert response =~ ~s(data-to="/episodics/#{episodic.id}")
    end
  end

  describe "footer" do
    test "shows the totals and the last successful scan on every Episodic page", %{conn: conn} do
      empty = episodic_fixture(%{title: "Empty"})
      episodic = episodic_fixture(%{title: "Footer"})
      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 3, episodic_id: episodic.id})
      # As on the list, specials and unaired episodes only count with a file.
      unaired = ~U[2999-01-01 00:00:00Z]
      episode_fixture(%{season: 1, index: 4, released_at: unaired, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 5, released_at: unaired, episodic_id: episodic.id})
      episode_fixture(%{season: 0, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 0, index: 2, episodic_id: episodic.id})
      episodic = Repo.preload(episodic, [:episodes, :path])

      for {season, episode} <- [{"1", "2"}, {"1", "5"}, {"0", "1"}] do
        matches = %{"season" => season, "episode" => episode}
        file = "/media/F.S0#{season}E0#{episode}.mkv"
        assert Episodical.Model.file_find_matching_episode(episodic, matches, file)
      end

      # Only an Episodic scan that succeeded counts, so the later failed scan,
      # an Artist's scan and other actions are ignored.
      at = fn log, time -> log |> Ecto.Changeset.change(inserted_at: time) |> Repo.update!() end

      scan = fn attrs ->
        log_fixture(Map.merge(%{action_taken: "scan_files", entity_type: "episodic"}, attrs))
      end

      at.(scan.(%{}), ~U[2026-03-04 05:06:07Z])
      at.(scan.(%{was_success: false}), ~U[2026-05-01 00:00:00Z])
      at.(scan.(%{entity_type: "artist"}), ~U[2026-05-02 00:00:00Z])
      at.(log_fixture(%{action_taken: "update_episodic"}), ~U[2026-06-01 00:00:00Z])

      for path <- [~p"/episodics", ~p"/episodics/#{episodic}", ~p"/episodics/#{empty}/edit"] do
        footer =
          conn
          |> get(path)
          |> html_response(200)
          |> Floki.parse_document!()
          |> Floki.find("footer")
          |> Floki.text()
          |> String.replace(~r/\s+/, " ")

        assert footer =~ "2 Episodics"
        assert footer =~ "5 Episodes (3 files)"
        assert footer =~ "Last scan: 2026-03-04 05:06 UTC"
      end
    end

    test "says when no scan has run, and is not shown outside Episodics", %{conn: conn} do
      footer = conn |> get(~p"/episodics") |> html_response(200) |> Floki.parse_document!()

      assert Floki.text(Floki.find(footer, "footer")) =~
               ~r/0 Episodics.*0 Episodes \(0 files\).*never/s

      refute conn |> get(~p"/audit") |> html_response(200) =~ "<footer"
    end
  end

  describe "new episodic" do
    test "renders form", %{conn: conn} do
      conn = get(conn, ~p"/episodics/new")
      response = html_response(conn, 200)
      assert response =~ "New Episodic"
      assert response =~ ~r/<input[^>]*name="episodic\[title\]"[^>]*autofocus/
    end

    test "selects the only Path and Provider by default", %{conn: conn} do
      path = path_fixture()
      provider = provider_fixture()
      # Providers for other model types don't count
      provider_fixture(%{name: "Artist provider", model_type: :artist})

      response = conn |> get(~p"/episodics/new") |> html_response(200)

      assert selected?(response, path.id)
      assert response =~ ~s(name="episodic[provider_id]")
      assert selected?(response, provider.id)
    end

    test "doesn't choose when there are several Paths or Providers", %{conn: conn} do
      paths = [path_fixture(%{name: "/one"}), path_fixture(%{name: "/two"})]
      providers = [provider_fixture(%{name: "One"}), provider_fixture(%{name: "Two"})]

      response = conn |> get(~p"/episodics/new") |> html_response(200)

      for record <- paths ++ providers do
        assert response =~ ~s(value="#{record.id}")
        refute selected?(response, record.id)
      end
    end

    test "prefills the title and Path from the query", %{conn: conn} do
      paths = [path_fixture(%{name: "/one"}), chosen = path_fixture(%{name: "/two"})]

      response =
        conn
        |> get(~p"/episodics/new?#{%{title: "The Wire", path_id: chosen.id}}")
        |> html_response(200)

      assert response =~ ~r/<input[^>]*name="episodic\[title\]"[^>]*value="The Wire"/
      assert selected?(response, chosen.id)
      refute selected?(response, hd(paths).id)
    end

    test "has no Provider choice when there are no episodic providers", %{conn: conn} do
      response = conn |> get(~p"/episodics/new") |> html_response(200)
      refute response =~ ~s(name="episodic[provider_id]")
    end
  end

  describe "create episodic with a provider" do
    setup do
      token = token_fixture()
      %{provider: Episodical.External.get_provider!(token.provider_id)}
    end

    test "links a single search result straight away", %{conn: conn, provider: provider} do
      stub_search("Single Match", [%{name: "Single Match", tvdb_id: "4242"}])
      Episodical.JobHelpers.stub_series(4242)

      conn = post(conn, ~p"/episodics", episodic: create_with(provider, "Single Match"))

      assert %{id: id} = redirected_params(conn)
      # Linking the match starts a metadata refresh
      assert Episodical.JobHelpers.wait_for_update(id)

      assert redirected_to(conn) == ~p"/episodics/#{id}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "matched to \"Single Match\""

      episodic = Episodical.Model.get_episodic!(id)
      assert episodic.provider_id == provider.id
      assert episodic.external_id == "4242"
    end

    test "goes to the selection page when there are several results",
         %{conn: conn, provider: provider} do
      stub_search("Many Matches", [
        %{name: "Many Matches", tvdb_id: "1"},
        %{name: "Many Matches (Remake)", tvdb_id: "2"}
      ])

      conn = post(conn, ~p"/episodics", episodic: create_with(provider, "Many Matches"))

      [episodic] =
        Enum.filter(Episodical.Model.list_episodics(), &(&1.title == "Many Matches"))

      assert redirected_to(conn) == ~p"/episodics/#{episodic}/associate/#{provider}"
      # Nothing is linked until a result is chosen
      assert episodic.provider_id == nil
    end

    test "leaves the provider unset when nothing matches", %{conn: conn, provider: provider} do
      stub_search("No Matches", [])

      conn = post(conn, ~p"/episodics", episodic: create_with(provider, "No Matches"))

      [episodic] =
        Enum.filter(Episodical.Model.list_episodics(), &(&1.title == "No Matches"))

      # Straight to the selection page, to search again or enter the series ID
      assert redirected_to(conn) == ~p"/episodics/#{episodic}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "found no matching series"
      assert episodic.provider_id == nil
    end

    test "still creates the episodic when the search fails", %{conn: conn, provider: provider} do
      stub_search("Failed Search", [], 500)

      conn = post(conn, ~p"/episodics", episodic: create_with(provider, "Failed Search"))

      assert %{id: id} = redirected_params(conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "couldn't be matched"
      assert Episodical.Model.get_episodic!(id).title == "Failed Search"
    end
  end

  describe "create episodic" do
    test "redirects to show when data is valid", %{conn: conn} do
      conn = post(conn, ~p"/episodics", episodic: @create_attrs)

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/episodics/#{id}"

      conn = get(conn, ~p"/episodics/#{id}")
      assert html_response(conn, 200) =~ "Episodic <b>some title</b>"
    end

    test "renders errors when data is invalid", %{conn: conn} do
      conn = post(conn, ~p"/episodics", episodic: @invalid_attrs)
      assert html_response(conn, 200) =~ "New Episodic"
    end
  end

  describe "edit episodic" do
    setup [:create_episodic]

    test "renders form for editing chosen episodic", %{conn: conn, episodic: episodic} do
      conn = get(conn, ~p"/episodics/#{episodic}/edit")
      assert html_response(conn, 200) =~ "Editing \"some title\""
    end
  end

  describe "update episodic" do
    setup [:create_episodic]

    test "redirects when data is valid", %{conn: conn, episodic: episodic} do
      conn = put(conn, ~p"/episodics/#{episodic}", episodic: @update_attrs)
      assert redirected_to(conn) == ~p"/episodics/#{episodic}"

      conn = get(conn, ~p"/episodics/#{episodic}")
      assert html_response(conn, 200) =~ "some updated status"
    end

    test "renders errors when data is invalid", %{conn: conn, episodic: episodic} do
      conn = put(conn, ~p"/episodics/#{episodic}", episodic: @invalid_attrs)
      assert html_response(conn, 200) =~ "Editing \"some title\""
    end
  end

  describe "show episodic" do
    test "shows the file linked to each episode", %{conn: conn} do
      episodic = episodic_fixture(%{title: "Linked Files"})
      episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episode_fixture(%{season: 1, index: 2, episodic_id: episodic.id})

      # Link a file the same way a scan does
      episodic = Repo.preload(episodic, [:episodes, :path])
      matches = %{"season" => "1", "episode" => "1"}
      filename = "/media/tvshows/Linked Files/Season 1/Linked.Files.S01E01.mkv"

      assert true == Episodical.Model.file_find_matching_episode(episodic, matches, filename)

      response = conn |> get(~p"/episodics/#{episodic}") |> html_response(200)
      assert response =~ filename
    end

    test "lists every file matched to an episode in its drawer", %{conn: conn} do
      episodic = episodic_fixture(%{title: "Two Copies"})
      episode = episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})

      episodic = Repo.preload(episodic, [:episodes, :path])
      matches = %{"season" => "1", "episode" => "1"}
      mkv = "/media/Two Copies/Season 1/Two.Copies.S01E01.mkv"
      avi = "/media/Two Copies/Season 1/Two.Copies.S01E01.avi"
      assert Episodical.Model.file_find_matching_episode(episodic, matches, mkv)
      assert Episodical.Model.file_find_matching_episode(episodic, matches, avi)

      response = conn |> get(~p"/episodics/#{episodic}") |> html_response(200)
      drawer = response |> Floki.parse_document!() |> Floki.find("#episode-files-#{episode.id}")

      assert Floki.text(drawer) =~ "Two.Copies.S01E01.mkv"
      assert Floki.text(drawer) =~ "Two.Copies.S01E01.avi"
      assert length(Floki.find(drawer, ~s(a[data-method="delete"]))) == 2
    end
  end

  describe "unmatch file" do
    setup [:create_episodic]

    test "removes the match and keeps the episode's other files", %{
      conn: conn,
      episodic: episodic
    } do
      episode = episode_fixture(%{season: 1, index: 1, episodic_id: episodic.id})
      episodic = Repo.preload(episodic, [:episodes, :path])
      matches = %{"season" => "1", "episode" => "1"}
      assert Episodical.Model.file_find_matching_episode(episodic, matches, "/media/A.S01E01.mkv")
      assert Episodical.Model.file_find_matching_episode(episodic, matches, "/media/A.S01E01.avi")

      [avi, mkv] = Repo.preload(episode, :files).files |> Enum.sort_by(& &1.name)

      conn = delete(conn, ~p"/episodics/#{episodic}/files/#{mkv.id}")
      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "A.S01E01.mkv"

      assert [remaining] = Repo.preload(episode, :files, force: true).files
      assert remaining.id == avi.id
    end

    test "leaves a file matched to another episodic alone", %{conn: conn, episodic: episodic} do
      other = episodic_fixture(%{title: "Other"})
      episode_fixture(%{season: 1, index: 1, episodic_id: other.id})
      other = Repo.preload(other, [:episodes, :path])
      matches = %{"season" => "1", "episode" => "1"}
      assert Episodical.Model.file_find_matching_episode(other, matches, "/media/B.S01E01.mkv")
      [file] = Repo.preload(other, :files).files

      conn = delete(conn, ~p"/episodics/#{episodic}/files/#{file.id}")
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Unable"
      assert Repo.reload(file)
    end
  end

  describe "path association" do
    setup [:create_episodic]

    test "create associates the chosen path", %{conn: conn} do
      path = path_fixture()
      conn = post(conn, ~p"/episodics", episodic: Map.put(@create_attrs, :path_id, path.id))

      assert %{id: id} = redirected_params(conn)
      assert Episodical.Model.get_episodic!(id).path_id == path.id
    end

    test "edit form preselects the current path", %{conn: conn, episodic: episodic} do
      path = path_fixture(%{name: "/media/shows"})
      {:ok, episodic} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      response = conn |> get(~p"/episodics/#{episodic}/edit") |> html_response(200)

      assert response =~ ~s(name="episodic[path_id]")
      assert response =~ "No path"

      assert response =~
               ~r/<option[^>]*(selected[^>]*value="#{path.id}"|value="#{path.id}"[^>]*selected)/
    end

    test "update associates and detaches a path", %{conn: conn, episodic: episodic} do
      path = path_fixture()

      conn = put(conn, ~p"/episodics/#{episodic}", episodic: %{path_id: path.id})
      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Episodical.Model.get_episodic!(episodic.id).path_id == path.id

      conn = put(build_conn(), ~p"/episodics/#{episodic}", episodic: %{path_id: ""})
      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Episodical.Model.get_episodic!(episodic.id).path_id == nil
    end

    test "update with an unknown path renders an error", %{conn: conn, episodic: episodic} do
      conn = put(conn, ~p"/episodics/#{episodic}", episodic: %{path_id: Ecto.UUID.generate()})

      response = html_response(conn, 200)
      assert response =~ "Editing \"some title\""
      assert response =~ "does not exist"
    end

    test "show displays the configured path", %{conn: conn, episodic: episodic} do
      response = conn |> get(~p"/episodics/#{episodic}") |> html_response(200)
      assert response =~ "Path: Not configured!"

      path = path_fixture(%{name: "/media/tvshows"})
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      response = build_conn() |> get(~p"/episodics/#{episodic}") |> html_response(200)
      assert response =~ "Path: /media/tvshows"
      refute response =~ "Scan files"
    end
  end

  describe "delete episodic" do
    setup [:create_episodic]

    test "deletes chosen episodic", %{conn: conn, episodic: episodic} do
      conn = delete(conn, ~p"/episodics/#{episodic}")
      assert redirected_to(conn) == ~p"/episodics"

      assert_error_sent 404, fn ->
        get(conn, ~p"/episodics/#{episodic}")
      end
    end
  end

  describe "watch" do
    setup [:create_episodic]

    test "toggles an episode between watched and unwatched without reloading",
         %{conn: conn, episodic: episodic} do
      # Shaped like a provider-loaded episode: never watched, no overview.
      episode =
        Repo.insert!(%Episodical.Model.Episodic.Episode{
          episodic_id: episodic.id,
          season: 1,
          index: 1,
          title: "Pilot",
          is_watched: false
        })

      # The Episodic page embeds the episode list as a LiveView
      assert conn |> get(~p"/episodics/#{episodic}") |> html_response(200) =~
               ~s(phx-value-id="#{episode.id}")

      {:ok, view, html} =
        live_isolated(conn, EpisodicalWeb.EpisodesLive, session: session(episodic))

      assert html =~ "Mark watched"

      button = "button[phx-value-id='#{episode.id}']"
      assert view |> element(button) |> render_click() =~ "Mark unwatched"

      watched = Repo.reload!(episode)
      assert watched.is_watched
      assert watched.watched_at != nil

      assert view |> element(button) |> render_click() =~ "Mark watched"

      unwatched = Repo.reload!(episode)
      refute unwatched.is_watched
      assert unwatched.watched_at == nil
    end

    test "leaves an episode from another episodic alone", %{conn: conn, episodic: episodic} do
      other = episodic_fixture(%{title: "Other"})
      episode = episode_fixture(%{episodic_id: other.id, is_watched: false})

      {:ok, view, _html} =
        live_isolated(conn, EpisodicalWeb.EpisodesLive, session: session(episodic))

      render_click(view, "toggle_watched", %{"id" => episode.id})

      refute Repo.reload!(episode).is_watched
    end

    test "marks a whole season watched, then unwatched", %{conn: conn, episodic: episodic} do
      earlier = ~U[2026-01-02 03:04:05.000000Z]

      insert = fn attrs ->
        Repo.insert!(
          struct(
            %Episodical.Model.Episodic.Episode{
              episodic_id: episodic.id,
              title: "Ep",
              is_watched: false
            },
            attrs
          )
        )
      end

      seen = insert.(%{season: 1, index: 1, is_watched: true, watched_at: earlier})
      unseen = insert.(%{season: 1, index: 2})
      next_season = insert.(%{season: 2, index: 1})
      # The same season of another Episodic isn't touched
      other =
        episode_fixture(%{
          episodic_id: episodic_fixture(%{title: "Other"}).id,
          season: 1,
          is_watched: false
        })

      {:ok, view, html} =
        live_isolated(conn, EpisodicalWeb.EpisodesLive, session: session(episodic))

      assert html =~ "Mark season watched"

      button = "button[phx-click='toggle_season_watched'][phx-value-season='1']"
      html = view |> element(button) |> render_click()

      assert Repo.reload!(unseen).is_watched
      # Already watched, so its watched date stays
      assert Repo.reload!(seen).watched_at == earlier
      refute Repo.reload!(next_season).is_watched
      refute Repo.reload!(other).is_watched
      assert html =~ "Mark season unwatched"
      assert view |> element("button[phx-value-season='2']") |> render() =~ "Mark season watched"

      view |> element(button) |> render_click()

      for episode <- [seen, unseen] do
        assert %{is_watched: false, watched_at: nil} = Repo.reload!(episode)
      end
    end

    defp session(episodic), do: %{"episodic_id" => episodic.id}
  end

  describe "refresh" do
    setup [:create_episodic_with_provider]

    test "enqueues a background update job", %{conn: conn, episodic: episodic} do
      conn = get(conn, ~p"/episodics/#{episodic}/refresh")

      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Audit page"

      assert eventually(fn ->
               Enum.any?(
                 Que.Persistence.completed(EpisodicalUpdate),
                 &(&1.arguments == %{"id" => episodic.id})
               )
             end)
    end

    defp create_episodic_with_provider(_) do
      token = token_fixture() |> Repo.preload([:provider])
      episodic = episodic_fixture(provider_id: token.provider.id)

      RequestStub.set_response(
        :get,
        "https://api4.thetvdb.com/v4/series/#{episodic.external_id}/extended?meta=episodes&short=true",
        {:ok,
         %{
           status_code: 200,
           body:
             Jason.encode!(%{
               status: "success",
               data: %{
                 id: episodic.external_id,
                 remoteIds: [%{sourceName: "IMDB", id: "tt666"}],
                 image: "https://example.com/img.png",
                 status: %{name: "continuing"},
                 nextAired: "2025-07-19",
                 overview: "This is the overview",
                 originalLanguage: "eng",
                 genres: [],
                 episodes: []
               }
             })
         }}
      )

      %{episodic: episodic}
    end
  end

  defp create_with(provider, title),
    do: Map.merge(@create_attrs, %{title: title, provider_id: provider.id})

  defp stub_search(title, results, status_code \\ 200) do
    query =
      URI.encode_query(%{
        "type" => "series",
        "query" => title,
        "year" => @create_attrs.release_year
      })

    RequestStub.set_response(
      :get,
      "https://api4.thetvdb.com/v4/search?#{query}",
      {:ok,
       %{
         status_code: status_code,
         body: Jason.encode!(%{status: "success", data: results})
       }}
    )
  end

  defp selected?(response, id),
    do: response =~ ~r/<option[^>]*(selected[^>]*value="#{id}"|value="#{id}"[^>]*selected)/

  defp escape(url), do: url |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  defp assert_in_order(response, titles) do
    positions =
      Enum.map(titles, fn title ->
        {position, _} = :binary.match(response, title)
        position
      end)

    assert positions == Enum.sort(positions), "expected #{inspect(titles)} in that order"
  end

  defp create_episodic(_) do
    episodic = episodic_fixture()
    %{episodic: episodic}
  end

  # Polls `fun` until it returns a truthy value or the timeout elapses, so that
  # assertions on asynchronously processed background jobs are deterministic.
  defp eventually(fun, timeout_ms \\ 5_000, interval_ms \\ 25) do
    cond do
      fun.() ->
        true

      timeout_ms <= 0 ->
        false

      true ->
        Process.sleep(interval_ms)
        eventually(fun, timeout_ms - interval_ms, interval_ms)
    end
  end
end
