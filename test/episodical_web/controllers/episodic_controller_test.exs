defmodule EpisodicalWeb.EpisodicControllerTest do
  use EpisodicalWeb.ConnCase

  alias Episodical.Repo
  alias Episodical.Workers.EpisodicalUpdate

  import Episodical.ExternalFixtures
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
  end

  describe "new episodic" do
    test "renders form", %{conn: conn} do
      conn = get(conn, ~p"/episodics/new")
      assert html_response(conn, 200) =~ "New Episodic"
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

  describe "refresh" do
    setup [:create_episodic_with_provider]

    test "enqueues a background update job", %{conn: conn, episodic: episodic} do
      conn = get(conn, ~p"/episodics/#{episodic}/refresh")

      assert redirected_to(conn) == ~p"/episodics/#{episodic}"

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
