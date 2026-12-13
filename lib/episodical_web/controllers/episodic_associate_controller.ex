defmodule EpisodicalWeb.EpisodicAssociateController do
  use EpisodicalWeb, :controller

  alias Episodical.Model
  alias Episodical.External

  # Searches by the episodic's title and year unless a different search was
  # entered on the page; a blank year searches every year.
  def show(conn, %{"id" => id, "episodic_id" => episodic_id} = params) do
    episodic = Model.get_episodic!(episodic_id)
    provider = External.get_provider!(id)

    query = search_param(params, "query", episodic.title)
    year = params |> search_param("year", to_string(episodic.release_year)) |> parse_year()

    case External.search_episodic_matches(provider, query, year) do
      {:ok, results} ->
        render(conn, :show,
          episodic: episodic,
          provider: provider,
          results: results,
          query: query,
          year: year,
          changeset: Model.change_episodic(episodic)
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> redirect(to: ~p"/episodics/#{episodic}")
    end
  end

  def create(
        conn,
        %{
          "episodic_id" => id,
          "external_id" => external_id,
          "provider_id" => provider_id
        } = params
      ) do
    episodic = Model.get_episodic!(id)
    provider = External.get_provider!(provider_id)

    with {:ok, external_id, message} <- check_series(provider, external_id, params["manual"]),
         {:ok, episodic} <- Model.associate_provider(episodic, provider, external_id) do
      conn
      |> put_flash(:info, message)
      |> redirect(to: ~p"/episodics/#{episodic}")
    else
      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Unable to associate the provider with this episodic.")
        |> redirect(to: ~p"/episodics/#{episodic}")

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> redirect(to: ~p"/episodics/#{episodic}/associate/#{provider}")
    end
  end

  # A series picked from the search results is known to exist; one entered by
  # hand is checked with the provider first.
  defp check_series(provider, external_id, "true") do
    with {:ok, external_id, name} <- External.find_episodic_series(provider, external_id) do
      {:ok, external_id, "Linked to \"#{name}\" on #{provider.name}. Its metadata is loading."}
    end
  end

  defp check_series(_provider, external_id, _manual),
    do: {:ok, external_id, "Episodic provider updated successfully. Its metadata is loading."}

  defp search_param(params, key, default) do
    case params do
      %{^key => value} when is_binary(value) -> String.trim(value)
      _ -> default
    end
  end

  defp parse_year(value) do
    case Integer.parse(value) do
      {year, ""} -> year
      _ -> nil
    end
  end
end
