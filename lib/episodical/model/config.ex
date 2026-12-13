defmodule Episodical.Model.Config do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
    id: binary(),
    name: String.t(),
    value: String.t(),
    is_active: bool(),
    inserted_at: DateTime.t(),
    updated_at: DateTime.t()
  }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "config" do
    field :name, :string
    field :value, :string
    field :is_active, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(artist, attrs) do
    artist
    |> cast(attrs, [:name, :value, :is_active])
    |> validate_required([:name, :value])
    |> validate_language()
  end

  # The language is used in TheTVDB API paths, so only allow a plain code.
  defp validate_language(changeset) do
    if get_field(changeset, :name) == "episodical_language" do
      validate_format(changeset, :value, ~r/^\s*[a-zA-Z]{2,8}\s*$/,
        message: "must be a TheTVDB language code, such as eng or jpn"
      )
    else
      changeset
    end
  end
end
