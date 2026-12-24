defmodule Episodical.Local.PathFolder do
  @moduledoc """
  A folder directly under a Path that looks like an Episodic no one has
  loaded yet, as found by the last check of that Path. An ignored folder is
  kept so later checks don't offer it again.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{
          id: binary,
          path_id: binary,
          name: String.t(),
          title: String.t(),
          is_ignored: boolean(),
          first_seen_at: DateTime.t(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "path_folders" do
    field :name, :string
    field :title, :string
    field :is_ignored, :boolean, default: false
    field :first_seen_at, :utc_datetime_usec

    belongs_to :path, Episodical.Local.Path

    timestamps(type: :utc_datetime)
  end
end
