defmodule Request do
  @headers ["Content-Type": "application/json"]

  # `options` are the request headers; `http_options` go to HTTPoison, such
  # as a longer `recv_timeout`.
  def get(url, params \\ %{}, options \\ [], http_options \\ []) do
    query =
      if params == %{} do
        ""
      else
        "?" <> URI.encode_query(params)
      end

    HTTPoison.get(url <> query, options, http_options)
  end

  def post(url, body, options \\ @headers) do
    HTTPoison.post(url, Jason.encode!(body), options)
  end
end
