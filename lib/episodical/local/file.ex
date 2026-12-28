defmodule Episodical.Local.File do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: binary,
          name: String.t(),
          last_checked_at: DateTime.t(),
          path: Episodical.Local.Path.t(),
          episodic: Episodical.Model.Episodic.t(),
          episode: Episodical.Model.Episodic.Episode.t(),
          artist: Episodical.Model.Artist.t(),
          song: Episodical.Model.Artist.Song.t(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "files" do
    field :name, :string
    field :last_checked_at, :utc_datetime_usec

    belongs_to :path, Episodical.Local.Path
    belongs_to :episodic, Episodical.Model.Episodic
    belongs_to :episode, Episodical.Model.Episodic.Episode
    belongs_to :artist, Episodical.Model.Artist
    belongs_to :song, Episodical.Model.Artist.Song

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(file, attrs) do
    file
    |> cast(attrs, [:name, :last_checked_at])
    |> put_assoc(:episodic, attrs["episodic"])
    |> put_assoc(:path, attrs["path"])
    |> put_assoc(:episode, attrs["episode"])
    |> put_given_assoc(attrs, :artist)
    |> put_given_assoc(attrs, :song)
    |> validate_required([:name])
  end

  # Episode files never set an Artist or Song, so those links are only
  # changed when given, rather than cleared.
  defp put_given_assoc(changeset, attrs, name) do
    case Map.fetch(attrs, Atom.to_string(name)) do
      {:ok, value} -> put_assoc(changeset, name, value)
      :error -> changeset
    end
  end
end
