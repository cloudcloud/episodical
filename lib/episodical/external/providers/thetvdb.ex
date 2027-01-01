defmodule Episodical.External.Provider.TheTVDB do
  require Logger

  alias Episodical.External.Provider
  alias Episodical.External.Token

  @base_url "https://api4.thetvdb.com/v4/"
  @headers [
    {"User-agent", "cloudcloud/episodical v#{Episodical.Application.version()}"},
    {"Accept", "application/json"}
  ]
  @service_type "thetvdb"
  @request_module Application.compile_env(:episodical, :http_adapter, Request)

  def service_type?, do: @service_type

  @doc """
  For a given model type, is this provider valid for it?
  """
  @spec valid_for?(String.t()) :: boolean()
  def valid_for?("episodic"), do: true
  def valid_for?(_), do: false

  @doc """
  Make an API call to retrieve potential matches for a given show.
  """
  @spec search_by_show_title(Provider.t(), String.t(), integer() | nil) :: {:ok, list()} | :error
  def search_by_show_title(
        %Provider{model_type: :episodic} = provider,
        title,
        year
      ) do
    # Without a year, the search covers every year
    query =
      %{"type" => "series", "query" => title, "year" => year}
      |> Map.reject(fn {_key, value} -> is_nil(value) end)
      |> URI.encode_query()

    case api_call(provider, "#{@base_url}search?#{query}") do
      {:ok, %{"status" => "success", "data" => data}} ->
        {:ok, data}

      _ ->
        :error
    end
  end

  @doc """
  Looks up a series by its TheTVDB id, returning its name, or `:error` when
  there's no such series (or the request fails).
  """
  @spec get_series_name(Provider.t(), String.t()) :: {:ok, String.t()} | :error
  def get_series_name(%Provider{model_type: :episodic} = provider, id) do
    case api_call(provider, "#{@base_url}series/#{id}") do
      {:ok, %{"data" => %{"name" => name}}} when is_binary(name) -> {:ok, name}
      _ -> :error
    end
  end

  @doc """
  Fetch the full detail for a specific series identifier, including its episodes.

  When `language` is given (a TheTVDB language code such as `"eng"` or `"jpn"`)
  and differs from the series' original language, the series overview and the
  episode names and overviews are replaced with TheTVDB's translations in that
  language. Anything without a translation keeps its original-language value,
  and a failed translation request falls back to the original data.
  """
  @spec get_series(Provider.t(), integer() | String.t(), String.t() | nil) ::
          {:ok, map()} | {:error} | {:error, term()}
  def get_series(%Provider{model_type: :episodic} = provider, id, language \\ nil) do
    case api_call(provider, "#{@base_url}series/#{id}/extended?meta=episodes&short=true") do
      {:ok, %{"data" => data} = response} when is_map(data) ->
        {:ok, %{response | "data" => translate_series(provider, id, data, language)}}

      other ->
        other
    end
  end

  # The most pages of translated episodes fetched for one series, as a guard
  # against a response that always claims there is a next page.
  @max_episode_pages 50

  defp translate_series(_provider, _id, data, nil), do: data
  defp translate_series(_provider, _id, %{"originalLanguage" => lang} = data, lang), do: data

  defp translate_series(provider, id, data, language) do
    data
    |> translate_overview(provider, id, language)
    |> translate_episodes(provider, id, language)
  end

  defp translate_overview(data, provider, id, language) do
    if translation_listed?(data["overviewTranslations"], language) do
      case api_call(provider, "#{@base_url}series/#{id}/translations/#{language}") do
        {:ok, %{"data" => %{"overview" => overview}}}
        when is_binary(overview) and overview != "" ->
          Map.put(data, "overview", overview)

        _ ->
          Logger.warning("No #{language} overview translation for series #{id}")
          data
      end
    else
      data
    end
  end

  # Series records list the languages their overview is translated into; when
  # the list is missing, try the request anyway.
  defp translation_listed?(available, language) when is_list(available),
    do: language in available

  defp translation_listed?(_available, _language), do: true

  defp translate_episodes(%{"episodes" => [_ | _] = episodes} = data, provider, id, language) do
    case episode_translations(provider, id, language, 0, %{}) do
      {:ok, translations} ->
        Map.put(
          data,
          "episodes",
          Enum.map(episodes, &apply_translation(&1, Map.get(translations, &1["id"])))
        )

      :error ->
        data
    end
  end

  defp translate_episodes(data, _provider, _id, _language), do: data

  defp episode_translations(_provider, _id, _language, @max_episode_pages, acc), do: {:ok, acc}

  defp episode_translations(provider, id, language, page, acc) do
    url = "#{@base_url}series/#{id}/episodes/default/#{language}?page=#{page}"

    case api_call(provider, url) do
      {:ok, %{"data" => %{"episodes" => episodes}} = response} when is_list(episodes) ->
        acc =
          Enum.reduce(episodes, acc, fn episode, acc -> Map.put(acc, episode["id"], episode) end)

        if get_in(response, ["links", "next"]) in [nil, ""] do
          {:ok, acc}
        else
          episode_translations(provider, id, language, page + 1, acc)
        end

      _ when page == 0 ->
        Logger.warning("No #{language} episode translations for series #{id}")
        :error

      _ ->
        Logger.warning("Stopped fetching #{language} episodes for series #{id} at page #{page}")
        {:ok, acc}
    end
  end

  defp apply_translation(episode, nil), do: episode

  defp apply_translation(episode, translated) do
    Enum.reduce(["name", "overview"], episode, fn key, episode ->
      case translated[key] do
        value when is_binary(value) and value != "" -> Map.put(episode, key, value)
        _ -> episode
      end
    end)
  end

  defp api_call(provider, url) do
    provider = Episodical.Repo.preload(provider, [:token])

    with {:ok, token} <- token_for(provider) do
      make_request(url, token.value)
    else
      _ -> {:error, "Unable to make request"}
    end
  end

  # A token fetched by retrieve_token/1 is not part of the association that was
  # preloaded above, so hand the token itself back instead of re-reading the
  # provider's (stale) token list, which is empty on a provider's first use.
  defp token_for(%Provider{token: tokens} = provider) do
    case Enum.find(tokens, & &1.is_valid) do
      %Token{} = token -> {:ok, token}
      nil -> retrieve_token(provider)
    end
  end

  defp retrieve_token(%Provider{access_key: key} = provider) do
    response =
      "#{@base_url}login"
      |> @request_module.post(%{"apikey" => key}, [
        {"Content-type", "application/json"} | @headers
      ])

    with {:ok, %{status_code: 200, body: body}} <- response,
         %{"data" => %{"token" => value}, "status" => "success"} <- Jason.decode!(body),
         {:ok, %Token{} = token} <-
           Episodical.External.create_token(%{
             value: value,
             expires_at: DateTime.shift(DateTime.now!("Etc/UTC"), month: 1),
             is_valid: true,
             provider_id: provider.id
           }) do
      {:ok, token}
    else
      _ -> :error
    end
  end

  defp make_request(url, key) do
    url
    |> @request_module.get(%{}, [{"Authorization", "Bearer #{key}"} | @headers])
    |> handle_response
  end

  defp handle_response({:ok, %{status_code: 401, body: _}}) do
    # TODO: token has expired, handle refreshing it
    {:error}
  end

  defp handle_response({:ok, %{status_code: 200, body: body}}) do
    {:ok, Jason.decode!(body)}
  end

  defp handle_response({:ok, %{status_code: _status, body: _body}}) do
    {:error}
  end

  defp handle_response({:error, _reason} = error), do: error

  defp handle_response(_unexpected), do: {:error, :unexpected_response}
end
