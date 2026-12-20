defmodule EpisodicalWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.

  See the `layouts` directory for all templates available.
  The "root" layout is a skeleton rendered as part of the
  application router. The "app" layout is set as the default
  layout on both `use EpisodicalWeb, :controller` and
  `use EpisodicalWeb, :live_view`.
  """
  use EpisodicalWeb, :html

  embed_templates "layouts/*"

  @doc """
  The footer on Episodic pages: how many Episodics and Episodes there are, how
  many files are matched to those Episodes, and when files were last scanned.
  """
  attr :summary, :map, required: true

  def episodic_footer(assigns) do
    ~H"""
    <footer class="px-10 py-4 lg:px-12 border-t border-zinc-200 text-sm text-zinc-500 flex flex-wrap gap-x-8 gap-y-1">
      <span>{pluralise(@summary.episodics, "Episodic", "Episodics")}</span>
      <span>
        {pluralise(@summary.episodes, "Episode", "Episodes")} ({pluralise(
          @summary.files,
          "file",
          "files"
        )})
      </span>
      <span>
        Last scan:
        <%= if @summary.last_scan_at do %>
          <time datetime={DateTime.to_iso8601(@summary.last_scan_at)}>
            {Calendar.strftime(@summary.last_scan_at, "%Y-%m-%d %H:%M UTC")}
          </time>
        <% else %>
          never
        <% end %>
      </span>
    </footer>
    """
  end

  defp pluralise(1, singular, _plural), do: "1 #{singular}"
  defp pluralise(count, _singular, plural), do: "#{count} #{plural}"
end
