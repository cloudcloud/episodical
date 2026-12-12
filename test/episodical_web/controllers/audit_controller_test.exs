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

    test "shows the raw entity when it can't be linked", %{conn: conn} do
      missing_id = Ecto.UUID.generate()
      log_fixture(%{entity_type: "episodic", entity_id: missing_id})
      log_fixture(%{entity_type: "artist", entity_id: "not-a-uuid"})

      response = conn |> get(~p"/audit") |> html_response(200)

      assert response =~ missing_id
      assert response =~ "not-a-uuid"
      refute response =~ ~s(href="/episodics/#{missing_id}")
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
end
