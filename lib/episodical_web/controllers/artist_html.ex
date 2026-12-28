defmodule EpisodicalWeb.ArtistHTML do
  use EpisodicalWeb, :html

  embed_templates "artist_html/*"

  @doc """
  Renders a artist form.
  """
  attr :changeset, Ecto.Changeset, required: true
  attr :action, :string, required: true
  attr :paths, :list, required: true, doc: "the Paths to choose from, as {name, id} options"
  attr :autofocus, :boolean, default: false, doc: "focus the first field when the page loads"

  def artist_form(assigns)
end
