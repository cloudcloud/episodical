defmodule Episodical.Audit.Log do
  use Ecto.Schema
  use Flop.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: binary(),
          debug: String.t(),
          action_taken: String.t(),
          entity_id: binary(),
          entity_type: String.t(),
          was_success: bool(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @page_sizes [25, 50, 100, 200]
  @default_page_size 50

  @flop_options [
    filterable: [],
    sortable: [:inserted_at, :id],
    default_order: %{order_by: [:inserted_at, :id], order_directions: [:desc, :desc]},
    pagination_types: [:page],
    default_pagination_type: :page,
    default_limit: @default_page_size,
    max_limit: Enum.max(@page_sizes)
  ]

  @doc """
  The page sizes the Audit page offers.
  """
  @spec page_sizes() :: [pos_integer]
  def page_sizes, do: @page_sizes

  @doc """
  The page size the Audit page uses when none is chosen.
  """
  @spec default_page_size() :: pos_integer
  def default_page_size, do: @default_page_size

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "logs" do
    field :debug, :string
    field :action_taken, :string
    field :entity_id, :binary
    field :entity_type, :string
    field :was_success, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(log, attrs) do
    log
    |> cast(attrs, [:action_taken, :entity_id, :entity_type, :was_success, :debug])
    |> validate_required([:action_taken, :entity_id, :entity_type, :was_success, :debug])
  end
end
