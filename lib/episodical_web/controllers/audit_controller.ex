defmodule EpisodicalWeb.AuditController do
  use EpisodicalWeb, :controller

  alias Episodical.Audit
  alias Episodical.Model

  def index(conn, params) do
    {logs, meta} = Audit.list_logs_paged(params)

    episodic_ids =
      for %{entity_type: "episodic", entity_id: id} <- logs, uniq: true, do: id

    render(conn, :index,
      logs: logs,
      meta: meta,
      episodics: Model.episodic_titles(episodic_ids)
    )
  end
end
