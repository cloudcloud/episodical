defmodule EpisodicalWeb.AuditHTML do
  @moduledoc """
  This module contains pages rendered by AuditController.

  See the `audit_html` directory for all templates available.
  """
  use EpisodicalWeb, :html

  alias Episodical.Audit.Log

  embed_templates "audit_html/*"

  @doc """
  Renders the entity an audit log refers to. Episodics that still exist are
  linked by title; anything else shows the raw type and id.
  """
  attr :log, Log, required: true
  attr :episodics, :map, required: true

  def entity(assigns) do
    assigns = assign(assigns, :title, episodic_title(assigns.log, assigns.episodics))

    ~H"""
    <.link
      :if={@title}
      navigate={~p"/episodics/#{@log.entity_id}"}
      class="font-semibold text-indigo-200 hover:text-zinc-500"
    >
      {@title}
    </.link>
    <span :if={!@title}>
      {@log.entity_type} <span class="font-mono text-xs text-zinc-400">{@log.entity_id}</span>
    </span>
    """
  end

  defp episodic_title(%Log{entity_type: "episodic", entity_id: id}, episodics),
    do: Map.get(episodics, id)

  defp episodic_title(_log, _episodics), do: nil

  def format_timestamp(nil), do: ""
  def format_timestamp(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")
end
