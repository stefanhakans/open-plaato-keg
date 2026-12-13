defmodule OpenPlaatoKeg.GrainfatherApi do
  @moduledoc """
  Reads recipes and brew sessions from the Grainfather community site, for
  importing them into the beverage library. Separate from the Grainfather
  module, which *sends* airlock data to Grainfather.

  Grainfather has no public API. This uses the private API of
  community.grainfather.com as documented by the reverse-engineered
  Home Assistant integration https://github.com/fidley/grainfather_integration
  (MIT); it may change without notice.

  Only the token from logging in is meant to be stored — never the password.
  """
  require Logger

  alias OpenPlaatoKeg.BeverageFields

  @base_url "https://community.grainfather.com/api"
  @max_session_pages 5

  @statuses %{
    5 => "planning",
    10 => "brewing",
    20 => "fermenting",
    30 => "conditioning",
    35 => "serving",
    40 => "completed"
  }

  # ── HTTP ───────────────────────────────────────────────────────────────

  @doc """
  Logs in with email and password. Returns `{:ok, %{token: token, name: name}}`
  or `{:error, reason}` ("invalid_credentials", "HTTP <status>", ...).
  """
  def login(email, password) do
    case request(:post, "/auth/login", nil, json: %{email: email, password: password}) do
      {:ok, body} when is_map(body) ->
        case body["api_token"] || body["accessToken"] || body["token"] do
          token when is_binary(token) and token != "" -> {:ok, %{token: token, name: user_name(body)}}
          _ -> {:error, "invalid_credentials"}
        end

      {:error, "unauthorized"} ->
        {:error, "invalid_credentials"}

      {:ok, _} ->
        {:error, "unexpected_response"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Lists the user's brew sessions (newest pages first, at most
  #{@max_session_pages} pages of ~10). Each entry is a raw session map with
  an embedded `recipe`.
  """
  def list_brew_sessions(token), do: list_brew_sessions(token, 1, [])

  defp list_brew_sessions(token, page, acc) do
    case request(:get, "/2/brew-sessions", token, params: [deleted: 0, page: page]) do
      {:ok, %{"data" => sessions} = body} when is_list(sessions) ->
        acc = acc ++ sessions

        if body["next_page_url"] && page < @max_session_pages do
          list_brew_sessions(token, page + 1, acc)
        else
          {:ok, acc}
        end

      {:ok, _} ->
        {:error, "unexpected_response"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Lists the user's recipes: `[%{\"id\" => .., \"name\" => .., ...}]`."
  def list_recipes(token) do
    case request(:get, "/recipes", token) do
      {:ok, recipes} when is_list(recipes) -> {:ok, recipes}
      {:ok, _} -> {:error, "unexpected_response"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Fetches one full recipe."
  def get_recipe(token, recipe_id) do
    with :ok <- valid_ids([recipe_id]) do
      case request(:get, "/recipes/#{recipe_id}", token) do
        {:ok, recipe} when is_map(recipe) -> {:ok, recipe}
        {:ok, _} -> {:error, "unexpected_response"}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc "Fetches one brew session (with its measured gravities)."
  def get_brew_session(token, recipe_id, session_id) do
    with :ok <- valid_ids([recipe_id, session_id]) do
      case request(:get, "/recipes/#{recipe_id}/brew-sessions/#{session_id}", token) do
        # The detail payload includes the user's api_token; drop it so it can't leak further.
        {:ok, session} when is_map(session) -> {:ok, Map.delete(session, "user")}
        {:ok, _} -> {:error, "unexpected_response"}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp request(method, path, token, opts \\ []) do
    headers =
      [{"accept", "application/json"}, {"cache-control", "no-cache"}] ++
        if(token, do: [{"authorization", "Bearer #{token}"}], else: [])

    req_opts =
      [method: method, base_url: @base_url, url: path, headers: headers]
      |> Keyword.merge(opts)
      |> Keyword.merge(Application.get_env(:open_plaato_keg, :grainfather_req_options, []))

    case Req.request(req_opts) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %{status: status}} when status in [401, 403] ->
        {:error, "unauthorized"}

      {:ok, %{status: status}} ->
        Logger.warning("GrainfatherApi: #{method} #{path} returned HTTP #{status}")
        {:error, "HTTP #{status}"}

      {:error, reason} ->
        Logger.error("GrainfatherApi: #{method} #{path} failed: #{inspect(reason)}")
        {:error, "request_failed"}
    end
  end

  # Ids come from our own URLs; only plain ids may go into the API path.
  defp valid_ids(ids) do
    if Enum.all?(ids, &(to_string(&1) =~ ~r/\A[A-Za-z0-9_-]+\z/)), do: :ok, else: {:error, "invalid_id"}
  end

  defp user_name(body) do
    case body["name"] do
      name when is_binary(name) and name != "" ->
        name

      _ ->
        [body["first_name"], body["last_name"]]
        |> Enum.filter(&(is_binary(&1) and &1 != ""))
        |> Enum.join(" ")
    end
  end

  # ── Mapping ────────────────────────────────────────────────────────────

  @doc "Summary of a brew session for choosing what to import."
  def session_summary(session) do
    recipe = map_or_empty(session["recipe"])

    %{
      id: session["id"],
      recipe_id: session["recipe_id"] || recipe["id"],
      name: recipe["name"] || session["name"] || "",
      batch_number: session["batch_number"],
      style: style_name(recipe),
      status: Map.get(@statuses, session["status"], to_string(session["status"] || "")),
      og: BeverageFields.format(BeverageFields.gravity(session["original_gravity"]), 3),
      fg: BeverageFields.format(BeverageFields.gravity(session["final_gravity"]), 3)
    }
  end

  @doc "Summary of a recipe for choosing what to import."
  def recipe_summary(recipe) do
    %{id: recipe["id"], name: recipe["name"] || "", status: recipe["status"] || ""}
  end

  @doc "Maps a full Grainfather recipe to a beverage."
  def recipe_to_beverage(recipe) do
    og = BeverageFields.gravity(recipe["og"] || recipe["original_gravity"])
    fg = BeverageFields.gravity(recipe["fg"] || recipe["final_gravity"])
    abv = BeverageFields.parse_number(recipe["abv"]) || BeverageFields.abv(og, fg)
    srm = BeverageFields.parse_number(recipe["srm"] || recipe["color"])

    %{
      name: to_string(recipe["name"] || ""),
      brewery: "",
      style: style_name(recipe),
      abv: BeverageFields.format(abv, 1),
      ibu: BeverageFields.format(BeverageFields.parse_number(recipe["ibu"]), 0),
      color: OpenPlaatoKeg.SrmColor.to_hex(srm),
      srm: BeverageFields.format(srm, 1),
      description: to_string(recipe["description"] || ""),
      tasting_notes: "",
      og: BeverageFields.format(og, 3),
      fg: BeverageFields.format(fg, 3),
      source: "grainfather",
      brewfather_batch_id: ""
    }
  end

  @doc """
  Maps a brew session and its full recipe to a beverage. Measured gravities
  from the session win over the recipe's; ABV is calculated from them when
  both OG and FG were measured.
  """
  def brew_session_to_beverage(session, recipe) do
    beverage = recipe_to_beverage(recipe)
    og = BeverageFields.gravity(session["original_gravity"])
    fg = BeverageFields.gravity(session["final_gravity"])

    beverage
    |> then(fn b -> if og, do: %{b | og: BeverageFields.format(og, 3)}, else: b end)
    |> then(fn b -> if fg, do: %{b | fg: BeverageFields.format(fg, 3)}, else: b end)
    |> then(fn b ->
      if og && fg, do: %{b | abv: BeverageFields.format(BeverageFields.abv(og, fg), 1)}, else: b
    end)
  end

  defp style_name(recipe) do
    recipe_style = map_or_empty(recipe["recipe_style"])

    [
      recipe_style["sub_category_name"],
      recipe_style["name"],
      recipe["style_name"],
      map_or_empty(recipe["style"])["name"]
    ]
    |> Enum.find("", &(is_binary(&1) and &1 != ""))
  end

  defp map_or_empty(value) when is_map(value), do: value
  defp map_or_empty(_), do: %{}
end
