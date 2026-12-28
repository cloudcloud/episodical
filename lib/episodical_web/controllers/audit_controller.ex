defmodule EpisodicalWeb.AuditController do
  use EpisodicalWeb, :controller

  alias Episodical.Audit
  alias Episodical.Model

  def index(conn, params) do
    {logs, meta} = Audit.list_logs_paged(params)

    render(conn, :index,
      logs: logs,
      meta: meta,
      names: %{
        "episodic" => Model.episodic_titles(entity_ids(logs, "episodic")),
        "artist" => Model.artist_names(entity_ids(logs, "artist"))
      }
    )
  end

  defp entity_ids(logs, type) do
    for %{entity_type: ^type, entity_id: id} <- logs, uniq: true, do: id
  end
end
