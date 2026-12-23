defmodule EpisodicalWeb.EpisodicHTML do
  use EpisodicalWeb, :html

  embed_templates "episodic_html/*"

  @doc """
  Renders a episodic form.
  """
  attr :changeset, Ecto.Changeset, required: true
  attr :action, :string, required: true
  attr :paths, :list, required: true
  attr :providers, :list, default: [], doc: "provider options; only shown when creating"
  attr :provider_id, :string, default: nil
  attr :autofocus, :boolean, default: false, doc: "focus the title field when the page loads"

  def episodic_form(assigns)
end
