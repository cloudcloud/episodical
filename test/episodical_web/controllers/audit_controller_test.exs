defmodule EpisodicalWeb.AuditControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.AuditFixtures
  import Episodical.ModelFixtures

  describe "index" do
    test "shows an empty state when nothing has been recorded", %{conn: conn} do
      conn = get(conn, ~p"/audit")
      response = html_response(conn, 200)

      assert response =~ "Audit"
      assert response =~ "No audit actions have been recorded yet."
    end

    test "links logs to the episodic they refer to", %{conn: conn} do
      episodic = episodic_fixture(%{title: "Linked Episodic"})

      log_fixture(%{
        entity_type: "episodic",
        entity_id: episodic.id,
        action_taken: "update_episodic",
        was_success: false
      })

      response = conn |> get(~p"/audit") |> html_response(200)

      assert response =~ "update_episodic"
      assert response =~ "Linked Episodic"
      assert response =~ ~s(href="/episodics/#{episodic.id}")
      assert response =~ "Failed"
    end

    test "links logs to the artist they refer to", %{conn: conn} do
      artist = artist_fixture(%{name: "Linked Artist"})
      log_fixture(%{entity_type: "artist", entity_id: artist.id, action_taken: "scan_files"})

      response = conn |> get(~p"/audit") |> html_response(200)

      assert response =~ "scan_files"
      assert response =~ "Linked Artist"
      assert response =~ ~s(href="/artists/#{artist.id}")
      refute response =~ ~s(href="/episodics/#{artist.id}")
    end

    test "links logs to the path they refer to", %{conn: conn} do
      path = Episodical.LocalFixtures.path_fixture(%{name: "/media/linked"})
      log_fixture(%{entity_type: "path", entity_id: path.id, action_taken: "check_path"})
      log_fixture(%{entity_type: "path", entity_id: Ecto.UUID.generate()})

      response = conn |> get(~p"/audit") |> html_response(200)

      assert response =~ "check_path"
      assert response =~ ~s(href="/paths/#{path.id}")
      assert response =~ "/media/linked"
      # Only the existing Path is linked
      assert length(Regex.scan(~r/href="\/paths\/[0-9a-f-]{36}"/, response)) == 1
    end

    test "shows the raw entity when it can't be linked", %{conn: conn} do
      missing_id = Ecto.UUID.generate()
      artist = artist_fixture()
      log_fixture(%{entity_type: "episodic", entity_id: missing_id})
      log_fixture(%{entity_type: "artist", entity_id: "not-a-uuid"})
      # An Artist's id logged against another type isn't linked to the Artist
      log_fixture(%{entity_type: "episodic", entity_id: artist.id})

      response = conn |> get(~p"/audit") |> html_response(200)

      assert response =~ missing_id
      assert response =~ "not-a-uuid"
      refute response =~ ~s(href="/episodics/#{missing_id}")
      refute response =~ ~s(href="/artists/#{artist.id}")
    end

    test "lists logs newest first", %{conn: conn} do
      log_fixture(%{action_taken: "older_action"})
      |> Ecto.Changeset.change(inserted_at: ~U[2026-01-01 00:00:00Z])
      |> Episodical.Repo.update!()

      log_fixture(%{action_taken: "newer_action"})

      response = conn |> get(~p"/audit") |> html_response(200)

      {newer, _} = :binary.match(response, "newer_action")
      {older, _} = :binary.match(response, "older_action")
      assert newer < older
    end
  end

  describe "index paging" do
    # Logs action_1 (oldest) to action_<count> (newest), a minute apart.
    defp insert_logs(count) do
      for n <- 1..count do
        log_fixture(%{action_taken: "action_#{n}"})
        |> Ecto.Changeset.change(inserted_at: DateTime.add(~U[2026-01-01 00:00:00Z], n, :minute))
        |> Episodical.Repo.update!()
      end
    end

    defp actions(response) do
      Regex.scan(~r/>\s*(action_\d+)\s*</, response, capture: :all_but_first)
      |> List.flatten()
    end

    test "shows the newest 50 by default and links to the next page", %{conn: conn} do
      insert_logs(51)

      response = conn |> get(~p"/audit") |> html_response(200)

      assert actions(response) == Enum.map(51..2//-1, &"action_#{&1}")
      assert response =~ "Showing 1–50 of 51"
      assert response =~ "Page 1 of 2"
      assert response =~ ~s(href="/audit?page=2")
      refute response =~ ~s(rel="prev")
      assert response =~ ~s(<option selected value="50">50</option>)
    end

    test "shows later pages at the chosen page size", %{conn: conn} do
      insert_logs(60)

      response = conn |> get(~p"/audit?page=2&page_size=25") |> html_response(200)

      assert actions(response) == Enum.map(35..11//-1, &"action_#{&1}")
      assert response =~ "Showing 26–50 of 60"
      assert response =~ ~s(href="/audit?page_size=25" rel="prev")
      assert response =~ ~s(href="/audit?page=3&amp;page_size=25" rel="next")
      assert response =~ ~s(<option selected value="25">25</option>)
    end

    test "falls back to 50 per page for sizes it doesn't offer", %{conn: conn} do
      insert_logs(51)

      response = conn |> get(~p"/audit?page_size=3") |> html_response(200)

      assert length(actions(response)) == 50
    end

    test "shows the last page for a page past the end", %{conn: conn} do
      insert_logs(30)

      response = conn |> get(~p"/audit?page=9&page_size=25") |> html_response(200)

      assert actions(response) == Enum.map(5..1//-1, &"action_#{&1}")
      assert response =~ "Showing 26–30 of 30"
      refute response =~ ~s(rel="next")
    end
  end
end
