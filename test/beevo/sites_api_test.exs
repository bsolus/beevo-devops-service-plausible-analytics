defmodule Beevo.SitesApiTest do
  @moduledoc """
  The contract `Preload.php` in beevo-cms-app-analytics relies on to register
  new projects.
  """
  use PlausibleWeb.ConnCase
  @moduletag :ce_build_only

  alias Plausible.{Goals, Repo, Site}

  setup [:create_user]

  setup %{conn: conn, user: user} do
    # keys created before teams existed have no team
    api_key = insert(:api_key, user: user, scopes: ["sites:provision:*"])
    {:ok, conn: with_key(conn, api_key)}
  end

  defp with_key(conn, api_key), do: put_req_header(conn, "authorization", "Bearer #{api_key.key}")

  defp post_json(conn, url, params), do: send_json(conn, :post, url, params)
  defp put_json(conn, url, params), do: send_json(conn, :put, url, params)

  defp send_json(conn, method, url, params) do
    conn
    |> put_req_header("content-type", "application/json")
    |> dispatch(@endpoint, method, url, JSON.encode!(params))
  end

  test "registers a new project", %{conn: conn, user: user} do
    assert %{"error" => _} = conn |> get("/api/v1/sites/loja.test") |> json_response(404)

    site = %{"domain" => "loja.test", "timezone" => "Europe/Lisbon"}
    assert ^site = conn |> post_json("/api/v1/sites", site) |> json_response(200)
    assert ^site = conn |> get("/api/v1/sites/loja.test") |> json_response(200)

    goal = %{"site_id" => "loja.test", "goal_type" => "event", "event_name" => "added_product"}

    assert %{"id" => id, "goal_type" => "event", "event_name" => "added_product"} =
             conn |> put_json("/api/v1/sites/goals", goal) |> json_response(200)

    assert %{"id" => ^id} = conn |> put_json("/api/v1/sites/goals", goal) |> json_response(200)

    site = Repo.get_by!(Site, domain: "loja.test")
    assert [%{event_name: "added_product"}] = Goals.for_site(site)
    assert Plausible.Teams.Memberships.site_role(site, user) == {:ok, {:team_member, :owner}}
  end

  test "has no limit on the number of sites", %{conn: conn} do
    for n <- 1..15 do
      params = %{"domain" => "loja#{n}.test", "timezone" => "Europe/Lisbon"}
      assert conn |> post_json("/api/v1/sites", params) |> json_response(200)
    end
  end

  test "uses the team of the API key", %{conn: conn, user: user} do
    site = new_site(owner: user)
    other_site = new_site(owner: new_user())
    team = Repo.preload(site, :team).team
    api_key = insert(:api_key, user: user, team: team, scopes: ["sites:provision:*"])
    conn = with_key(conn, api_key)

    params = %{"domain" => "loja.test", "timezone" => "Europe/Lisbon"}
    assert conn |> post_json("/api/v1/sites", params) |> json_response(200)
    assert Repo.get_by!(Site, domain: "loja.test").team_id == team.id
    assert conn |> get("/api/v1/sites/#{other_site.domain}") |> json_response(404)
  end

  test "can't see or change sites of others", %{conn: conn} do
    site = new_site(owner: new_user())
    goal = %{"site_id" => site.domain, "goal_type" => "event", "event_name" => "x"}

    assert conn |> get("/api/v1/sites/#{site.domain}") |> json_response(404)
    assert conn |> put_json("/api/v1/sites/goals", goal) |> json_response(404)
    assert Goals.for_site(site) == []

    params = %{"domain" => site.domain, "timezone" => "Europe/Lisbon"}

    assert %{"error" => "domain: " <> _} =
             conn |> post_json("/api/v1/sites", params) |> json_response(400)
  end

  test "guests with the viewer role have no access", %{conn: conn, user: user} do
    site = new_site(owner: new_user())
    add_guest(site, user: user, role: :viewer)

    assert conn |> get("/api/v1/sites/#{site.domain}") |> json_response(404)
  end

  test "rejects invalid parameters", %{conn: conn, user: user} do
    site = new_site(owner: user)

    for params <- [%{}, %{"domain" => "loja.test", "timezone" => "Nope"}] do
      assert %{"error" => _} = conn |> post_json("/api/v1/sites", params) |> json_response(400)
    end

    for params <- [
          %{},
          %{"site_id" => site.domain},
          %{"site_id" => site.domain, "goal_type" => "nope"},
          %{"site_id" => site.domain, "goal_type" => "event"},
          %{"site_id" => site.domain, "goal_type" => "event", "event_name" => ""}
        ] do
      assert %{"error" => _} =
               conn |> put_json("/api/v1/sites/goals", params) |> json_response(400)
    end
  end

  test "requires a key with the sites:provision:* scope", %{conn: conn, user: user} do
    stats_key = insert(:api_key, user: user)

    assert build_conn() |> get("/api/v1/sites/loja.test") |> json_response(401)
    assert conn |> with_key(stats_key) |> get("/api/v1/sites/loja.test") |> json_response(401)

    assert conn
           |> with_key(%{key: "wrong"})
           |> post_json("/api/v1/sites", %{"domain" => "loja.test", "timezone" => "Etc/UTC"})
           |> json_response(401)

    refute Repo.get_by(Site, domain: "loja.test")
  end
end
