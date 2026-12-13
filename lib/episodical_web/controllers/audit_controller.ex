defmodule EpisodicalWeb.AuditController do
  use EpisodicalWeb, :controller

  alias Episodical.Audit
  alias Episodical.Model

  def index(conn, _params) do
    logs = Audit.list_logs()

    episodic_ids =
      for %{entity_type: "episodic", entity_id: id} <- logs, uniq: true, do: id

    render(conn, :index, logs: logs, episodics: Model.episodic_titles(episodic_ids))
  end
end
