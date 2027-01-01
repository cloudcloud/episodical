defmodule Episodical.Model.Episodic.Episode do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: binary(),
          index: Integer.t(),
          title: String.t(),
          season: Integer.t(),
          released_at: DateTime.t(),
          is_watched: bool(),
          watched_at: DateTime.t(),
          overview: String.t(),
          external_id: String.t(),
          provider: Episodical.External.Provider.t(),
          episodic: Episodic.t(),
          files: [Episodical.Local.File.t()],
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  alias Episodical.Model.Episodic

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "episodic_episodes" do
    field :index, :integer
    field :title, :string
    field :season, :integer
    field :released_at, :utc_datetime
    field :is_watched, :boolean, default: false
    field :watched_at, :utc_datetime_usec
    field :overview, :string
    field :external_id, :string

    belongs_to :provider, Episodical.External.Provider
    belongs_to :episodic, Episodic
    has_many :files, Episodical.Local.File

    timestamps(type: :utc_datetime_usec)
  end

  @doc false
  def changeset(episode, attrs) do
    episode
    |> cast(attrs, [
      :episodic_id,
      :index,
      :title,
      :season,
      :released_at,
      :is_watched,
      :watched_at,
      :overview
    ])
    |> validate_required([
      :index,
      :title,
      :season,
      :released_at,
      :is_watched,
      :watched_at,
      :overview
    ])
  end

  @doc """
  Marks the episode watched now, or unwatched when it already was. Only the
  watched fields change, so episodes missing provider details still update.
  """
  def watched_changeset(episode) do
    if episode.is_watched do
      change(episode, is_watched: false, watched_at: nil)
    else
      change(episode, is_watched: true, watched_at: DateTime.utc_now())
    end
  end
end
