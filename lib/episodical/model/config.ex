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
    |> validate_filename_pattern()
  end

  # Files are matched to episodes through the pattern's named groups, so a
  # pattern without them would quietly match nothing.
  defp validate_filename_pattern(changeset) do
    with "episodic_filename_pattern" <- get_field(changeset, :name),
         value when is_binary(value) <- get_change(changeset, :value) do
      case filename_pattern_problem(value) do
        nil -> changeset
        problem -> add_error(changeset, :value, problem)
      end
    else
      _ -> changeset
    end
  end

  @doc """
  Checks an `episodic_filename_pattern` value, returning `nil` when it's usable
  or a description of the problem: it must be a valid regex with `season` and
  `episode` named groups, such as `.+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)`.
  """
  @spec filename_pattern_problem(String.t()) :: String.t() | nil
  def filename_pattern_problem(value) do
    case Regex.compile(value) do
      {:ok, regex} ->
        case ["episode", "season"] -- Regex.names(regex) do
          [] ->
            nil

          missing ->
            "must have named #{Enum.join(missing, " and ")} group(s), " <>
              "like (?<season>\\d+) and (?<episode>\\d+)"
        end

      {:error, {reason, _position}} ->
        "is not a valid regex: #{reason}"
    end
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
