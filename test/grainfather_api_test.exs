defmodule OpenPlaatoKeg.GrainfatherApiTest do
  # Mutates application env (the HTTP stub), so not async.
  use ExUnit.Case

  alias OpenPlaatoKeg.GrainfatherApi

  # Shapes follow the payloads documented by fidley/grainfather_integration;
  # the values are made up.
  @recipe %{
    "id" => 1001,
    "name" => "Fixture Pale Ale",
    "description" => "A made-up test recipe",
    "og" => 1.052,
    "fg" => 1.011,
    "abv" => 5.4,
    "ibu" => 31.6,
    "srm" => 6.3,
    "recipe_style" => %{"name" => "Pale American Ale", "sub_category_name" => "Blonde Ale"}
  }

  @session %{
    "id" => 2002,
    "recipe_id" => 1001,
    "batch_number" => 7,
    "status" => 20,
    "original_gravity" => 1.055,
    "final_gravity" => 1.009,
    "recipe" => %{"id" => 1001, "name" => "Fixture Pale Ale", "recipe_style" => %{"sub_category_name" => "Blonde Ale"}}
  }

  # Tests run with --no-start; Req.Test needs the :req application running.
  setup_all do
    {:ok, _} = Application.ensure_all_started(:req)
    :ok
  end

  setup do
    Application.put_env(:open_plaato_keg, :grainfather_req_options, plug: {Req.Test, __MODULE__}, retry: false)
    on_exit(fn -> Application.delete_env(:open_plaato_keg, :grainfather_req_options) end)
  end

  describe "mapping" do
    test "recipe → beverage" do
      assert GrainfatherApi.recipe_to_beverage(@recipe) == %{
               name: "Fixture Pale Ale",
               brewery: "",
               style: "Blonde Ale",
               abv: "5.4",
               ibu: "32",
               og: "1.052",
               fg: "1.011",
               srm: "6.3",
               color: "#F8A600",
               description: "A made-up test recipe",
               tasting_notes: "",
               source: "grainfather",
               brewfather_batch_id: ""
             }
    end

    test "brew session → beverage uses measured gravities and recalculates ABV" do
      beverage = GrainfatherApi.brew_session_to_beverage(@session, @recipe)

      assert %{og: "1.055", fg: "1.009", abv: "6.0", ibu: "32", style: "Blonde Ale", source: "grainfather"} = beverage
    end

    test "brew session without measurements keeps the recipe's values" do
      session = %{@session | "original_gravity" => 0, "final_gravity" => nil}

      assert %{og: "1.052", fg: "1.011", abv: "5.4"} = GrainfatherApi.brew_session_to_beverage(session, @recipe)
    end

    test "missing values stay empty and ABV falls back to OG/FG" do
      assert %{abv: "", ibu: "", srm: "", style: "", color: "#c9a849"} =
               GrainfatherApi.recipe_to_beverage(%{"name" => "Bare"})

      assert %{abv: "5.3"} = GrainfatherApi.recipe_to_beverage(%{"og" => "1.050", "fg" => "1.010"})
    end

    test "style falls back through the known field names, ignoring non-map styles" do
      assert %{style: "IPA"} = GrainfatherApi.recipe_to_beverage(%{"recipe_style" => %{"name" => "IPA"}})
      assert %{style: "Stout"} = GrainfatherApi.recipe_to_beverage(%{"style_name" => "Stout"})
      assert %{style: ""} = GrainfatherApi.recipe_to_beverage(%{"style" => "free text"})
    end

    test "session summary for the list" do
      assert GrainfatherApi.session_summary(@session) == %{
               id: 2002,
               recipe_id: 1001,
               name: "Fixture Pale Ale",
               batch_number: 7,
               style: "Blonde Ale",
               status: "fermenting",
               og: "1.055",
               fg: "1.009"
             }
    end
  end

  describe "HTTP" do
    test "login returns the token and name" do
      Req.Test.stub(__MODULE__, fn conn ->
        assert conn.method == "POST"
        assert conn.request_path == "/api/auth/login"
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Poison.decode!(body) == %{"email" => "brewer@example.com", "password" => "secret"}
        Req.Test.json(conn, %{"api_token" => "tok123", "name" => "Test Brewer", "id" => 1})
      end)

      assert {:ok, %{token: "tok123", name: "Test Brewer"}} = GrainfatherApi.login("brewer@example.com", "secret")
    end

    test "login with wrong credentials" do
      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{}) end)

      assert {:error, "invalid_credentials"} = GrainfatherApi.login("brewer@example.com", "wrong")
    end

    test "brew sessions are fetched page by page with the bearer token" do
      Req.Test.stub(__MODULE__, fn conn ->
        assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer tok123"]
        conn = Plug.Conn.fetch_query_params(conn)
        assert conn.query_params["deleted"] == "0"

        case conn.query_params["page"] do
          "1" -> Req.Test.json(conn, %{"data" => [@session], "next_page_url" => "https://x/api/2/brew-sessions?page=2"})
          "2" -> Req.Test.json(conn, %{"data" => [%{@session | "id" => 2003}], "next_page_url" => nil})
        end
      end)

      assert {:ok, [%{"id" => 2002}, %{"id" => 2003}]} = GrainfatherApi.list_brew_sessions("tok123")
    end

    test "session detail drops the embedded user (which carries the api token)" do
      Req.Test.stub(__MODULE__, fn conn ->
        assert conn.request_path == "/api/recipes/1001/brew-sessions/2002"
        Req.Test.json(conn, Map.put(@session, "user", %{"api_token" => "tok123"}))
      end)

      assert {:ok, session} = GrainfatherApi.get_brew_session("tok123", 1001, "2002")
      refute Map.has_key?(session, "user")
    end

    test "rejected token and invalid ids" do
      Req.Test.stub(__MODULE__, fn conn -> conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{}) end)

      assert {:error, "unauthorized"} = GrainfatherApi.list_recipes("expired")
      assert {:error, "invalid_id"} = GrainfatherApi.get_recipe("tok123", "../users/me")
    end
  end
end
