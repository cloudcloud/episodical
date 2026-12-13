defmodule EpisodicalWeb.EpisodicAssociateController do
  use EpisodicalWeb, :controller

  alias Episodical.Model
  alias Episodical.External

  def show(conn, %{"id" => id, "episodic_id" => episodic_id}) do
    episodic = Model.get_episodic!(episodic_id)
    provider = External.get_provider!(id)

    case External.search_episodic_matches(provider, episodic.title, episodic.release_year) do
      {:ok, results} ->
        render(conn, :show,
          episodic: episodic,
          provider: provider,
          results: results,
          changeset: Model.change_episodic(episodic)
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> redirect(to: ~p"/episodics/#{episodic}")
    end
  end

  def create(conn, %{
        "episodic_id" => id,
        "external_id" => external_id,
        "provider_id" => provider_id
      }) do
    episodic = Model.get_episodic!(id)
    provider = External.get_provider!(provider_id)

    case Model.associate_provider(episodic, provider, external_id) do
      {:ok, episodic} ->
        conn
        |> put_flash(:info, "Episodic provider updated successfully. Its metadata is loading.")
        |> redirect(to: ~p"/episodics/#{episodic}")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Unable to associate the provider with this episodic.")
        |> redirect(to: ~p"/episodics/#{episodic}")
    end
  end
end
