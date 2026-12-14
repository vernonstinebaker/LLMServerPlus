import NIOHTTP1
@testable import ServerCore
import Testing

struct ManagementAPIRouterTests {
    // MARK: - Lifecycle routes

    @Test("POST /shutdown routes to system.shutdown")
    func shutdownRoute() {
        #expect(Router.route(method: .POST, path: "/shutdown") == .system(.shutdown))
    }

    @Test("POST /reload routes to system.reload")
    func reloadRoute() {
        #expect(Router.route(method: .POST, path: "/reload") == .system(.reload))
    }

    @Test("GET /shutdown returns notFound")
    func shutdownGetNotFound() {
        #expect(Router.route(method: .GET, path: "/shutdown") == .notFound)
    }

    // MARK: - Settings routes

    @Test("GET /settings routes to settings.get")
    func settingsGetRoute() {
        #expect(Router.route(method: .GET, path: "/settings") == .settings(.get))
    }

    @Test("PUT /settings routes to settings.put")
    func settingsPutRoute() {
        #expect(Router.route(method: .PUT, path: "/settings") == .settings(.put))
    }

    @Test("PATCH /settings routes to settings.patch")
    func settingsPatchRoute() {
        #expect(Router.route(method: .PATCH, path: "/settings") == .settings(.patch))
    }

    // MARK: - Providers routes

    @Test("GET /providers routes to providers.list")
    func providersGetRoute() {
        #expect(Router.route(method: .GET, path: "/providers") == .providers(.list))
    }

    @Test("POST /providers routes to providers.upsert")
    func providersUpsertRoute() {
        #expect(Router.route(method: .POST, path: "/providers") == .providers(.upsert))
    }

    @Test("DELETE /providers/openai routes to providers.delete")
    func providersDeleteRoute() {
        #expect(Router.route(method: .DELETE, path: "/providers/openai") == .providers(.delete(name: "openai")))
    }

    @Test("GET /providers/health routes to providers.allHealth")
    func providersHealthRoute() {
        #expect(Router.route(method: .GET, path: "/providers/health") == .providers(.allHealth))
    }

    @Test("GET /providers/openai/health routes to providers.health")
    func providerHealthRoute() {
        #expect(Router.route(method: .GET, path: "/providers/openai/health") == .providers(.health(name: "openai")))
    }

    @Test("GET /providers/my-provider/health routes to providers.health with hyphenated name")
    func providerHealthHyphenatedName() {
        #expect(Router
            .route(method: .GET, path: "/providers/my-provider/health") == .providers(.health(name: "my-provider")))
    }

    // MARK: - Models health route

    @Test("GET /models/health routes to models.health")
    func modelsHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/health") == .models(.health))
    }

    @Test("GET /models still routes to existing models.list")
    func modelsRouteUnchanged() {
        #expect(Router.route(method: .GET, path: "/models") == .models(.list))
    }

    // MARK: - Models local/remote routes

    @Test("GET /models/local routes to models.local")
    func modelsLocalGetRoute() {
        #expect(Router.route(method: .GET, path: "/models/local") == .models(.local))
    }

    @Test("GET /models/local/health routes to models.localHealth")
    func modelsLocalHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/local/health") == .models(.localHealth))
    }

    @Test("GET /models/remote routes to models.remote")
    func modelsRemoteGetRoute() {
        #expect(Router.route(method: .GET, path: "/models/remote") == .models(.remote))
    }

    @Test("GET /models/remote/health routes to models.remoteHealth")
    func modelsRemoteHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/remote/health") == .models(.remoteHealth))
    }

    @Test("POST /models/unload routes to models.unload")
    func modelsUnloadRoute() {
        #expect(Router.route(method: .POST, path: "/models/unload") == .models(.unload))
        #expect(Router.route(method: .GET, path: "/models/unload") == .notFound)
    }

    @Test("POST /v1/models/unload round-trips through normalize")
    func modelsUnloadNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/unload")
        #expect(Router.route(method: .POST, path: path) == .models(.unload))
    }

    @Test("GET /providers/{name}/models routes percent-encoded names")
    func providerModelsPercentEncodedRoute() {
        #expect(
            Router.route(method: .GET, path: "/providers/Command%20Code/models")
                == .providers(.models(name: "Command Code"))
        )
        #expect(
            Router.route(
                method: .GET,
                path: Router.normalize("/v1/providers/Command%20Code/models")
            ) == .providers(.models(name: "Command Code"))
        )
    }

    @Test("GET /providers/{name}/models routes to providers.models")
    func providerModelsRoute() {
        #expect(Router
            .route(method: .GET, path: "/providers/Openrouter/models") == .providers(.models(name: "Openrouter")))
    }

    @Test("GET /v1/models/local round-trips through normalize")
    func modelsLocalNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/local")
        #expect(Router.route(method: .GET, path: path) == .models(.local))
    }

    @Test("GET /v1/models/remote round-trips through normalize")
    func modelsRemoteNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/remote")
        #expect(Router.route(method: .GET, path: path) == .models(.remote))
    }

    // MARK: - MCP servers routes

    @Test("GET /mcp/servers routes to mcpServers.get")
    func mcpServersGetRoute() {
        #expect(Router.route(method: .GET, path: "/mcp/servers") == .mcpServers(.get))
    }

    @Test("POST /mcp/servers routes to mcpServers.upsert")
    func mcpServersUpsertRoute() {
        #expect(Router.route(method: .POST, path: "/mcp/servers") == .mcpServers(.upsert))
    }

    @Test("DELETE /mcp/servers/myserver routes to mcpServers.delete")
    func mcpServersDeleteRoute() {
        #expect(Router.route(method: .DELETE, path: "/mcp/servers/myserver") == .mcpServers(.delete(name: "myserver")))
    }

    @Test("GET /mcp/servers/myserver/health routes to mcpServers.health")
    func mcpServerHealthRoute() {
        #expect(Router
            .route(method: .GET, path: "/mcp/servers/myserver/health") == .mcpServers(.health(name: "myserver")))
    }

    // MARK: - Full URL round-trips through normalize then route

    @Test("POST /v1/shutdown round-trips through normalize")
    func shutdownNormalizeRoundTrip() {
        let path = Router.normalize("/v1/shutdown")
        #expect(Router.route(method: .POST, path: path) == .system(.shutdown))
    }

    @Test("GET /v1/settings round-trips through normalize")
    func settingsNormalizeRoundTrip() {
        let path = Router.normalize("/v1/settings")
        #expect(Router.route(method: .GET, path: path) == .settings(.get))
    }

    @Test("GET /v1/providers round-trips through normalize")
    func providersNormalizeRoundTrip() {
        let path = Router.normalize("/v1/providers")
        #expect(Router.route(method: .GET, path: path) == .providers(.list))
    }

    @Test("GET /v1/models/health round-trips through normalize")
    func modelsHealthNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/health")
        #expect(Router.route(method: .GET, path: path) == .models(.health))
    }

    @Test("GET /v1/mcp/servers round-trips through normalize")
    func mcpServersNormalizeRoundTrip() {
        let path = Router.normalize("/v1/mcp/servers")
        #expect(Router.route(method: .GET, path: path) == .mcpServers(.get))
    }

    // MARK: - Percent-encoded names

    @Test("GET /mcp/servers/Apple%20Notes/health routes to mcpServers.health with decoded name")
    func mcpServerHealthPercentEncoded() {
        #expect(Router
            .route(method: .GET, path: "/mcp/servers/Apple%20Notes/health") ==
            .mcpServers(.health(name: "Apple Notes")))
    }

    @Test("DELETE /mcp/servers/Apple%20Notes routes to mcpServers.delete with decoded name")
    func mcpServersDeletePercentEncoded() {
        #expect(Router
            .route(method: .DELETE, path: "/mcp/servers/Apple%20Notes") == .mcpServers(.delete(name: "Apple Notes")))
    }

    @Test("GET /providers/My%20Provider/health routes to providers.health with decoded name")
    func providerHealthPercentEncoded() {
        #expect(Router
            .route(method: .GET, path: "/providers/My%20Provider/health") == .providers(.health(name: "My Provider")))
    }

    @Test("DELETE /providers/My%20Provider routes to providers.delete with decoded name")
    func providersDeletePercentEncoded() {
        #expect(Router
            .route(method: .DELETE, path: "/providers/My%20Provider") == .providers(.delete(name: "My Provider")))
    }
}
