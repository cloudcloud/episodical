defmodule Episodical.External.Provider.TheTVDBTest do
  use Episodical.DataCase

  alias Episodical.External.Provider.TheTVDB
  alias Episodical.External.Token

  import Episodical.ExternalFixtures

  @api "https://api4.thetvdb.com/v4"

  describe "search_by_show_title/3" do
    test "fetches a token on first use and searches with it" do
      provider = provider_fixture()
      query = URI.encode_query(%{"type" => "series", "query" => "Survivor", "year" => 2000})

      RequestStub.set_response(
        :post,
        "https://api4.thetvdb.com/v4/login",
        {:ok,
         %{
           status_code: 200,
           body: Jason.encode!(%{"status" => "success", "data" => %{"token" => "fresh-token"}})
         }}
      )

      RequestStub.set_response(
        :get,
        "https://api4.thetvdb.com/v4/search?#{query}",
        {:ok,
         %{
           status_code: 200,
           body:
             Jason.encode!(%{
               "status" => "success",
               "data" => [%{"name" => "Survivor", "tvdb_id" => 76733}]
             })
         }}
      )

      assert {:ok, [%{"name" => "Survivor", "tvdb_id" => 76733}]} =
               TheTVDB.search_by_show_title(provider, "Survivor", 2000)

      assert [%Token{value: "fresh-token"}] = Repo.preload(provider, :token).token
    end

    test "reuses an existing valid token" do
      token = token_fixture()
      provider = Repo.get!(Episodical.External.Provider, token.provider_id)
      query = URI.encode_query(%{"type" => "series", "query" => "Survivor", "year" => 2000})

      RequestStub.set_response(
        :get,
        "https://api4.thetvdb.com/v4/search?#{query}",
        {:ok, %{status_code: 200, body: Jason.encode!(%{"status" => "success", "data" => []})}}
      )

      assert {:ok, []} = TheTVDB.search_by_show_title(provider, "Survivor", 2000)
      assert Repo.aggregate(Token, :count) == 1
    end

    test "returns an error instead of crashing when the token cannot be fetched" do
      provider = provider_fixture()

      RequestStub.set_response(
        :post,
        "https://api4.thetvdb.com/v4/login",
        {:ok, %{status_code: 401, body: "{}"}}
      )

      assert :error = TheTVDB.search_by_show_title(provider, "Survivor", 2000)
    end
  end

  describe "search_by_show_title/3 without a year" do
    test "leaves the year out of the search" do
      token = token_fixture()
      provider = Repo.get!(Episodical.External.Provider, token.provider_id)
      query = URI.encode_query(%{"type" => "series", "query" => "Any Year"})

      stub_get("#{@api}/search?#{query}", %{"status" => "success", "data" => []})

      assert {:ok, []} = TheTVDB.search_by_show_title(provider, "Any Year", nil)
    end
  end

  describe "get_series_name/2" do
    setup do
      token = token_fixture()
      %{provider: Repo.get!(Episodical.External.Provider, token.provider_id)}
    end

    test "returns the series' name", %{provider: provider} do
      stub_get("#{@api}/series/8001", %{"status" => "success", "data" => %{"name" => "Found"}})

      assert {:ok, "Found"} = TheTVDB.get_series_name(provider, "8001")
    end

    test "returns :error for an unknown series", %{provider: provider} do
      stub_response("#{@api}/series/8002", {:ok, %{status_code: 404, body: "{}"}})

      assert :error = TheTVDB.get_series_name(provider, "8002")
    end
  end

  describe "get_series/3" do
    setup do
      token = token_fixture()
      %{provider: Repo.get!(Episodical.External.Provider, token.provider_id)}
    end

    test "returns the series as-is when no language is given", %{provider: provider} do
      stub_series(9001)

      assert {:ok, %{"data" => data}} = TheTVDB.get_series(provider, 9001)
      assert data["overview"] == "Original overview"
      assert Enum.map(data["episodes"], & &1["name"]) == ["Pilot", "Second", "Third"]
    end

    test "returns the series as-is when the language is its original language",
         %{provider: provider} do
      stub_series(9002)
      stub_overview(9002, "eng", "Should not be used")

      assert {:ok, %{"data" => data}} = TheTVDB.get_series(provider, 9002, "eng")
      assert data["overview"] == "Original overview"
    end

    test "translates the overview and episodes, across pages", %{provider: provider} do
      stub_series(9003)
      stub_overview(9003, "jpn", "日本語の概要")

      stub_get("#{@api}/series/9003/episodes/default/jpn?page=0", %{
        "status" => "success",
        "data" => %{
          "episodes" => [
            %{"id" => 1, "name" => "パイロット", "overview" => "最初のエピソード"},
            # A blank translation keeps the original value
            %{"id" => 2, "name" => "", "overview" => nil}
          ]
        },
        "links" => %{"next" => "#{@api}/series/9003/episodes/default/jpn?page=1"}
      })

      stub_get("#{@api}/series/9003/episodes/default/jpn?page=1", %{
        "status" => "success",
        "data" => %{"episodes" => [%{"id" => 3, "name" => "第三話"}]},
        "links" => %{"next" => nil}
      })

      assert {:ok, %{"data" => data}} = TheTVDB.get_series(provider, 9003, "jpn")
      assert data["overview"] == "日本語の概要"

      assert [
               %{"id" => 1, "name" => "パイロット", "overview" => "最初のエピソード"},
               %{"id" => 2, "name" => "Second", "overview" => "Second overview"},
               %{"id" => 3, "name" => "第三話", "overview" => "Third overview"}
             ] = data["episodes"]
    end

    test "skips the overview when the series doesn't list that translation",
         %{provider: provider} do
      stub_series(9004, %{"overviewTranslations" => ["eng"]})
      stub_overview(9004, "jpn", "Should not be used")

      assert {:ok, %{"data" => data}} = TheTVDB.get_series(provider, 9004, "jpn")
      assert data["overview"] == "Original overview"
    end

    test "keeps the original episodes when their translations can't be fetched",
         %{provider: provider} do
      stub_series(9005)
      stub_overview(9005, "jpn", "日本語の概要")

      stub_response(
        "#{@api}/series/9005/episodes/default/jpn?page=0",
        {:ok, %{status_code: 404, body: "{}"}}
      )

      assert {:ok, %{"data" => data}} = TheTVDB.get_series(provider, 9005, "jpn")
      assert data["overview"] == "日本語の概要"
      assert Enum.map(data["episodes"], & &1["name"]) == ["Pilot", "Second", "Third"]
    end
  end

  defp stub_series(id, overrides \\ %{}) do
    stub_get(
      "#{@api}/series/#{id}/extended?meta=episodes&short=true",
      %{
        "status" => "success",
        "data" =>
          Map.merge(
            %{
              "id" => id,
              "originalLanguage" => "eng",
              "overview" => "Original overview",
              "overviewTranslations" => ["eng", "jpn"],
              "episodes" => [
                %{"id" => 1, "name" => "Pilot", "overview" => "Pilot overview"},
                %{"id" => 2, "name" => "Second", "overview" => "Second overview"},
                %{"id" => 3, "name" => "Third", "overview" => "Third overview"}
              ]
            },
            overrides
          )
      }
    )
  end

  defp stub_overview(id, language, overview) do
    stub_get("#{@api}/series/#{id}/translations/#{language}", %{
      "status" => "success",
      "data" => %{"language" => language, "name" => "Name", "overview" => overview}
    })
  end

  defp stub_get(url, body),
    do: stub_response(url, {:ok, %{status_code: 200, body: Jason.encode!(body)}})

  defp stub_response(url, response), do: RequestStub.set_response(:get, url, response)
end
