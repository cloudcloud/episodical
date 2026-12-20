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

  @doc """
  Renders which entries the page shows and links to the previous and next
  pages.
  """
  attr :meta, Flop.Meta, required: true

  def pagination(assigns) do
    %{current_page: page, page_size: size, total_count: total} = assigns.meta
    first = (page - 1) * size + 1

    assigns = assign(assigns, first: first, last: min(first + size - 1, total))

    ~H"""
    <nav
      id="audit-pagination"
      aria-label="Audit pages"
      class="mt-6 flex items-center justify-between text-sm text-zinc-400"
    >
      <p>Showing {@first}–{@last} of {@meta.total_count}</p>
      <div class="flex items-center gap-4">
        <.link
          :if={@meta.has_previous_page?}
          href={page_path(@meta, @meta.previous_page)}
          rel="prev"
          class="font-semibold text-indigo-200 hover:text-indigo-500"
        >
          ← Previous
        </.link>
        <span>Page {@meta.current_page} of {@meta.total_pages}</span>
        <.link
          :if={@meta.has_next_page?}
          href={page_path(@meta, @meta.next_page)}
          rel="next"
          class="font-semibold text-indigo-200 hover:text-indigo-500"
        >
          Next →
        </.link>
      </div>
    </nav>
    """
  end

  @doc """
  The Audit URL for `page`, keeping the current page size unless it is the
  default.
  """
  def page_path(%Flop.Meta{page_size: page_size}, page) do
    params =
      [page: page, page_size: page_size]
      |> Enum.reject(fn {key, value} ->
        (key == :page and value == 1) or
          (key == :page_size and value == Log.default_page_size())
      end)

    ~p"/audit?#{params}"
  end

  defp episodic_title(%Log{entity_type: "episodic", entity_id: id}, episodics),
    do: Map.get(episodics, id)

  defp episodic_title(_log, _episodics), do: nil

  def format_timestamp(nil), do: ""
  def format_timestamp(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")
end
