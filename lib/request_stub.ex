defmodule RequestStub do
  @moduledoc false

  def start_link(_opts) do
    Agent.start_link(fn -> %{} end, name: __MODULE__)
  end

  def get(url, _params \\ %{}, _options \\ [], _http_options \\ []) do
    IO.inspect("URL attempted via RequestStub: #{url}")

    Agent.get_and_update(__MODULE__, fn responses ->
      case Map.get(responses, {:get, url}, :ok) do
        # A sequence answers each request with its next response, then keeps
        # answering with its last one
        {:sequence, [response]} ->
          {response, responses}

        {:sequence, [response | rest]} ->
          {response, Map.put(responses, {:get, url}, {:sequence, rest})}

        response ->
          {response, responses}
      end
    end)
  end

  def post(url, _body, _options \\ []) do
    Agent.get(__MODULE__, &Map.get(&1, {:post, url}, :ok))
  end

  def set_response(method, url, response) do
    Agent.update(__MODULE__, &Map.put(&1, {method, url}, response))
  end
end
