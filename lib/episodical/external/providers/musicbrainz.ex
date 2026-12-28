defmodule Episodical.External.Provider.MusicBrainz do
  @moduledoc """
  Reads Artists and their album discography from the MusicBrainz web service
  (https://musicbrainz.org/doc/MusicBrainz_API).

  MusicBrainz needs no access key, but it does require every request to send
  a User-Agent naming the application, its version, and a way to contact its
  maintainers, and it allows one request per second on average. Requests are
  paced through `Episodical.External.Provider.MusicBrainz.RateLimiter`, which
  every caller shares.
  """

  require Logger

  alias Episodical.External.Provider
  alias Episodical.External.Provider.MusicBrainz.RateLimiter

  @base_url "https://musicbrainz.org/ws/2/"
  @headers [
    {"User-Agent",
     "Episodical/#{Episodical.Application.version()} ( https://github.com/cloudcloud/episodical )"},
    {"Accept", "application/json"}
  ]
  # MusicBrainz can take several seconds to answer when it's busy
  @http_options [timeout: 30_000, recv_timeout: 30_000]
  @service_type "musicbrainz"
  @request_module Application.compile_env(:episodical, :http_adapter, Request)

  # Browse requests return at most 100 entries a page; this caps how many
  # pages of release groups are read for one Artist.
  @page_size 100
  @max_pages 10

  def service_type?, do: @service_type

  @doc """
  For a given model type, is this provider valid for it?
  """
  @spec valid_for?(String.t()) :: boolean()
  def valid_for?("artist"), do: true
  def valid_for?(_), do: false

  @doc """
  Searches for artists by name, returning MusicBrainz's matches in order of
  its score, best first.
  """
  @spec search_artists(Provider.t(), String.t()) :: {:ok, list()} | :error
  def search_artists(%Provider{model_type: :artist}, name) do
    query =
      URI.encode_query([{"query", ~s(artist:"#{escape(name)}")}, {"fmt", "json"}, {"limit", 10}])

    case api_call("#{@base_url}artist?#{query}") do
      {:ok, %{"artists" => artists}} when is_list(artists) -> {:ok, artists}
      _ -> :error
    end
  end

  @doc """
  Looks up an artist by its MusicBrainz id, returning its name, or `:error`
  when there's no such artist (or the request fails).
  """
  @spec get_artist_name(Provider.t(), String.t()) :: {:ok, String.t()} | :error
  def get_artist_name(%Provider{model_type: :artist}, id) do
    case api_call("#{@base_url}artist/#{URI.encode(id)}?fmt=json") do
      {:ok, %{"name" => name}} when is_binary(name) -> {:ok, name}
      _ -> :error
    end
  end

  @doc """
  Fetches an artist and every album and EP in its discography, without their
  songs (see `get_album_songs/2`).

  Returns the artist as a map with `"id"`, `"name"`, `"formed_year"` (an
  integer, or nil when unknown), `"base_location"` (the artist's area, or
  nil), and `"albums"`. Each album has `"id"` (the release group's id),
  `"title"`, `"released_at"` (a `Date`, or nil), `"album_type"` (its primary
  type with any secondary types, such as `"Album"`, `"EP"` or
  `"Album · Live"`), and `"default_included"`: true for studio albums and EPs,
  the ones without a secondary type such as Live or Compilation.
  """
  @spec get_artist(Provider.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get_artist(%Provider{model_type: :artist}, id) do
    with {:ok, %{"name" => name} = artist} <-
           api_call("#{@base_url}artist/#{URI.encode(id)}?fmt=json"),
         {:ok, groups} <- album_groups(id, 0, []) do
      {:ok,
       %{
         "id" => artist["id"],
         "name" => name,
         "formed_year" => year(get_in(artist, ["life-span", "begin"])),
         "base_location" => get_in(artist, ["area", "name"]),
         "albums" => Enum.map(groups, &album/1)
       }}
    else
      {:ok, _unexpected} -> {:error, :unexpected_response}
      {:error, reason} -> {:error, reason}
    end
  end

  defp album_groups(_artist_id, @max_pages, acc), do: {:ok, acc}

  defp album_groups(artist_id, page, acc) do
    query =
      URI.encode_query([
        {"artist", artist_id},
        {"type", "album|ep"},
        {"fmt", "json"},
        {"limit", @page_size},
        {"offset", page * @page_size}
      ])

    case api_call("#{@base_url}release-group?#{query}") do
      {:ok, %{"release-groups" => groups} = response} when is_list(groups) ->
        acc = acc ++ Enum.filter(groups, &(&1["primary-type"] in ["Album", "EP"]))
        seen = (page + 1) * @page_size

        if groups == [] or seen >= (response["release-group-count"] || 0) do
          {:ok, acc}
        else
          album_groups(artist_id, page + 1, acc)
        end

      {:ok, _unexpected} ->
        {:error, :unexpected_response}

      {:error, reason} when page == 0 ->
        {:error, reason}

      {:error, reason} ->
        Logger.warning(
          "Stopped reading albums for artist #{artist_id} at page #{page}: #{inspect(reason)}"
        )

        {:ok, acc}
    end
  end

  defp album(group) do
    secondary = group["secondary-types"] || []

    %{
      "id" => group["id"],
      "title" => group["title"],
      "released_at" => date(group["first-release-date"]),
      "album_type" => Enum.join([group["primary-type"] | secondary], " · "),
      "default_included" => secondary == []
    }
  end

  @doc """
  Fetches the songs of an album (a release group), taken from its earliest
  official release, or its earliest release of any kind (such as a promo)
  when it has no official one. Each song has `"id"` (the recording's id),
  `"title"`, `"track_index"` (counting across every disc), and
  `"length_seconds"` (nil when unknown).

  MusicBrainz lists at most 25 releases with their tracks per request, which
  covers the original release of all but the most reissued albums. Returns
  `:error` when the album has no release or can't be read.
  """
  @spec get_album_songs(Provider.t(), String.t()) :: {:ok, [map()]} | :error
  def get_album_songs(%Provider{model_type: :artist}, group_id) do
    with {:ok, []} <- releases(group_id, [{"status", "official"}]),
         {:ok, []} <- releases(group_id, []) do
      Logger.warning("No releases for release group #{group_id}")
      :error
    else
      {:ok, releases} ->
        {:ok, releases |> Enum.min_by(&release_order/1) |> tracks()}

      _ ->
        Logger.warning("No tracks loaded for release group #{group_id}")
        :error
    end
  end

  defp releases(group_id, filters) do
    query =
      URI.encode_query(
        [{"release-group", group_id}] ++
          filters ++ [{"inc", "recordings"}, {"fmt", "json"}, {"limit", 25}]
      )

    case api_call("#{@base_url}release?#{query}") do
      {:ok, %{"releases" => releases}} when is_list(releases) -> {:ok, releases}
      _ -> :error
    end
  end

  # Earliest first, undated releases last; on the same date, the release with
  # fewer tracks is usually the standard edition.
  defp release_order(release) do
    date = release["date"]

    {date in [nil, ""], date || "",
     length(Enum.flat_map(release["media"] || [], &(&1["tracks"] || [])))}
  end

  defp tracks(release) do
    (release["media"] || [])
    |> Enum.sort_by(& &1["position"])
    |> Enum.flat_map(&(&1["tracks"] || []))
    |> Enum.with_index(1)
    |> Enum.map(fn {track, index} ->
      %{
        "id" => get_in(track, ["recording", "id"]) || track["id"],
        "title" => track["title"],
        "track_index" => index,
        "length_seconds" => seconds(track["length"] || get_in(track, ["recording", "length"]))
      }
    end)
  end

  defp seconds(ms) when is_integer(ms), do: round(ms / 1000)
  defp seconds(_ms), do: nil

  # MusicBrainz dates are "YYYY", "YYYY-MM" or "YYYY-MM-DD"; partial dates
  # are taken as the start of their year or month.
  defp date(value) when is_binary(value) do
    case String.split(value, "-") do
      [y] -> parse_date(y, "01", "01")
      [y, m] -> parse_date(y, m, "01")
      [y, m, d] -> parse_date(y, m, d)
      _ -> nil
    end
  end

  defp date(_value), do: nil

  defp parse_date(y, m, d) do
    case Date.from_iso8601("#{y}-#{m}-#{d}") do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp year(value) do
    case date(value) do
      %Date{year: year} -> year
      nil -> nil
    end
  end

  # Lucene treats these characters as syntax, so they're escaped to search
  # for the name as written.
  defp escape(name), do: String.replace(name, ~r/([+\-&|!(){}\[\]^"~*?:\\\/])/, "\\\\\\1")

  # MusicBrainz answers 503 when its rate limit is exceeded (it counts every
  # client sharing an IP address), and can be slow to answer when busy, so
  # those requests are retried after a growing pause.
  @retries 5

  defp api_call(url, attempt \\ 0) do
    RateLimiter.wait()

    case url |> @request_module.get(%{}, @headers, @http_options) |> handle_response() do
      {:error, reason} when attempt < @retries and reason in [:rate_limited, :timeout] ->
        Process.sleep(interval() * 2 ** (attempt + 1))
        api_call(url, attempt + 1)

      result ->
        result
    end
  end

  defp interval, do: Application.get_env(:episodical, :musicbrainz_request_interval_ms, 1000)

  defp handle_response({:ok, %{status_code: 200, body: body}}) do
    case Jason.decode(body) do
      {:ok, decoded} -> {:ok, decoded}
      {:error, _} -> {:error, :invalid_json}
    end
  end

  defp handle_response({:ok, %{status_code: 404}}), do: {:error, :not_found}
  defp handle_response({:ok, %{status_code: 503}}), do: {:error, :rate_limited}
  defp handle_response({:ok, %{status_code: status}}), do: {:error, {:status, status}}
  defp handle_response({:error, %{reason: :timeout}}), do: {:error, :timeout}
  defp handle_response({:error, reason}), do: {:error, reason}
  defp handle_response(_unexpected), do: {:error, :unexpected_response}
end
