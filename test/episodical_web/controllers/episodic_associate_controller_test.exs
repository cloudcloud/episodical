defmodule EpisodicalWeb.EpisodicAssociateControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.ExternalFixtures
  import Episodical.ModelFixtures

  describe "#show happy path" do
    setup do
      [status_code: 200]
    end

    setup [:setup_data]

    test "will display the selection of provider based results", %{
      conn: conn,
      provider: provider,
      episodic: episodic
    } do
      conn = get(conn, ~p"/episodics/#{episodic}/associate/#{provider}")
      response = html_response(conn, 200)

      assert response =~ episodic.title
    end
  end

  describe "#show unhappy path" do
    setup do
      [status_code: 401]
    end

    setup [:setup_data]

    test "will redirect upon receiving an error", %{
      conn: conn,
      provider: provider,
      episodic: episodic
    } do
      conn = get(conn, ~p"/episodics/#{episodic}/associate/#{provider}")
      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
    end
  end

  describe "#show searching again" do
    setup [:setup_manual]

    test "searches with the entered title, and without a year when it's blank",
         %{conn: conn, provider: provider, episodic: episodic} do
      stub_search(%{"type" => "series", "query" => "Don't F**k with Cats"}, [
        %{name: "Don't F**k with Cats: Hunting an Internet Killer", tvdb_id: "370010"}
      ])

      search = %{query: "Don't F**k with Cats", year: ""}

      response =
        conn
        |> get(~p"/episodics/#{episodic}/associate/#{provider}?#{search}")
        |> html_response(200)

      assert response =~ "Hunting an Internet Killer"
    end

    test "offers another search and the series ID when nothing matches",
         %{conn: conn, provider: provider, episodic: episodic} do
      stub_search(%{"type" => "series", "query" => "Nothing Here", "year" => 2019}, [])

      search = %{query: "Nothing Here", year: "2019"}

      response =
        conn
        |> get(~p"/episodics/#{episodic}/associate/#{provider}?#{search}")
        |> html_response(200)

      assert response =~ "No series matched"
      assert response =~ "Search again"
      assert response =~ ~s(name="external_id")
    end
  end

  describe "#create with a series ID entered by hand" do
    setup [:setup_manual]

    test "checks the ID with the provider, then links it",
         %{conn: conn, provider: provider, episodic: episodic} do
      stub_get("https://api4.thetvdb.com/v4/series/370010", 200, %{
        status: "success",
        data: %{id: 370_010, name: "Don't F**k with Cats: Hunting an Internet Killer"}
      })

      Episodical.JobHelpers.stub_series(370_010)

      conn =
        post(conn, ~p"/episodics/#{episodic}/associate", %{
          provider_id: provider.id,
          external_id: " 370010 ",
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Linked to \"Don't F**k with Cats"

      episodic = Episodical.Model.get_episodic!(episodic.id)
      assert episodic.external_id == "370010"
      assert episodic.provider_id == provider.id

      assert Episodical.JobHelpers.wait_for_update(episodic.id)
    end

    test "rejects an ID that isn't a number",
         %{conn: conn, provider: provider, episodic: episodic} do
      conn =
        post(conn, ~p"/episodics/#{episodic}/associate", %{
          provider_id: provider.id,
          external_id: "dont-fk-with-cats",
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/episodics/#{episodic}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "is a number"
      assert Episodical.Model.get_episodic!(episodic.id).provider_id == nil
    end

    test "rejects an ID the provider doesn't know",
         %{conn: conn, provider: provider, episodic: episodic} do
      stub_get("https://api4.thetvdb.com/v4/series/999999999", 404, %{status: "failure"})

      conn =
        post(conn, ~p"/episodics/#{episodic}/associate", %{
          provider_id: provider.id,
          external_id: "999999999",
          manual: "true"
        })

      assert redirected_to(conn) == ~p"/episodics/#{episodic}/associate/#{provider}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "no series with ID 999999999"
      assert Episodical.Model.get_episodic!(episodic.id).provider_id == nil
    end
  end

  describe "#show with a provider that is not TheTVDB" do
    test "redirects with a flash instead of raising", %{conn: conn} do
      provider = provider_fixture(%{service_type: "tvmaze"})
      episodic = episodic_fixture()

      conn = get(conn, ~p"/episodics/#{episodic}/associate/#{provider}")

      assert redirected_to(conn) == ~p"/episodics/#{episodic}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "not supported"
    end
  end

  describe "#create happy path" do
    setup [:setup_create]

    test "clicking a link will associate the provider result with the episodic and redirect", %{
      conn: conn,
      provider: provider,
      episodic: episodic
    } do
      Episodical.JobHelpers.stub_series(666)

      conn =
        post(conn, ~p"/episodics/#{episodic}/associate", %{
          provider_id: provider.id,
          external_id: "666"
        })

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/episodics/#{id}"

      episodic = Episodical.Model.get_episodic!(episodic.id)
      assert episodic.external_id == "666"

      # Associating starts a metadata refresh
      assert Episodical.JobHelpers.wait_for_update(episodic.id)
    end
  end

  defp setup_manual(_) do
    token = token_fixture() |> Episodical.Repo.preload([:provider])
    episodic = episodic_fixture(%{title: "Don't Fuck with Cats: Hunting an Internet Killer"})

    %{provider: token.provider, episodic: episodic}
  end

  defp stub_search(query, results) do
    stub_get(
      "https://api4.thetvdb.com/v4/search?#{URI.encode_query(query)}",
      200,
      %{status: "success", data: results}
    )
  end

  defp stub_get(url, status_code, body) do
    RequestStub.set_response(
      :get,
      url,
      {:ok, %{status_code: status_code, body: Jason.encode!(body)}}
    )
  end

  defp setup_create(_) do
    token = token_fixture() |> Episodical.Repo.preload([:provider])
    episodic = episodic_fixture()

    %{provider: token.provider, episodic: episodic}
  end

  defp setup_data(context) do
    token = token_fixture() |> Episodical.Repo.preload([:provider])
    episodic = episodic_fixture()

    query =
      %{"type" => "series", "query" => episodic.title, "year" => episodic.release_year}
      |> URI.encode_query()

    RequestStub.set_response(
      :get,
      "https://api4.thetvdb.com/v4/search?#{query}",
      {:ok,
       %{
         status_code: context[:status_code],
         body:
           %{
             status: "success",
             data: [
               %{
                 name: episodic.title,
                 first_air_time: "2025-05-03",
                 overview: episodic.overview,
                 tvdb_id: "tv123"
               }
             ]
           }
           |> Jason.encode!()
       }}
    )

    %{provider: token.provider, episodic: episodic}
  end
end
