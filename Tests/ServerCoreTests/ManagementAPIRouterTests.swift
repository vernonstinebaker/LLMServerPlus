import LLMServerModels
import NIOHTTP1
@testable import ServerCore
import Testing

struct ManagementAPIRouterTests {
    // MARK: - Lifecycle routes

    @Test("POST /shutdown routes to v1Shutdown")
    func shutdownRoute() {
        #expect(Router.route(method: .POST, path: "/shutdown") == .v1Shutdown)
    }

    @Test("POST /reload routes to v1Reload")
    func reloadRoute() {
        #expect(Router.route(method: .POST, path: "/reload") == .v1Reload)
    }

    @Test("GET /shutdown returns notFound")
    func shutdownGetNotFound() {
        #expect(Router.route(method: .GET, path: "/shutdown") == .notFound)
    }

    // MARK: - Settings routes

    @Test("GET /settings routes to v1SettingsGet")
    func settingsGetRoute() {
        #expect(Router.route(method: .GET, path: "/settings") == .v1SettingsGet)
    }

    @Test("PUT /settings routes to v1SettingsPut")
    func settingsPutRoute() {
        #expect(Router.route(method: .PUT, path: "/settings") == .v1SettingsPut)
    }

    @Test("PATCH /settings routes to v1SettingsPatch")
    func settingsPatchRoute() {
        #expect(Router.route(method: .PATCH, path: "/settings") == .v1SettingsPatch)
    }

    // MARK: - Providers routes

    @Test("GET /providers routes to v1ProvidersGet")
    func providersGetRoute() {
        #expect(Router.route(method: .GET, path: "/providers") == .v1ProvidersGet)
    }

    @Test("POST /providers routes to v1ProvidersUpsert")
    func providersUpsertRoute() {
        #expect(Router.route(method: .POST, path: "/providers") == .v1ProvidersUpsert)
    }

    @Test("DELETE /providers/openai routes to v1ProvidersDelete(name:openai)")
    func providersDeleteRoute() {
        #expect(Router.route(method: .DELETE, path: "/providers/openai") == .v1ProvidersDelete(name: "openai"))
    }

    @Test("GET /providers/health routes to v1ProvidersHealth")
    func providersHealthRoute() {
        #expect(Router.route(method: .GET, path: "/providers/health") == .v1ProvidersHealth)
    }

    @Test("GET /providers/openai/health routes to v1ProviderHealth(name:openai)")
    func providerHealthRoute() {
        #expect(Router.route(method: .GET, path: "/providers/openai/health") == .v1ProviderHealth(name: "openai"))
    }

    @Test("GET /providers/my-provider/health routes to v1ProviderHealth with hyphenated name")
    func providerHealthHyphenatedName() {
        #expect(Router
            .route(method: .GET, path: "/providers/my-provider/health") == .v1ProviderHealth(name: "my-provider"))
    }

    // MARK: - Models health route

    @Test("GET /models/health routes to v1ModelsHealth")
    func modelsHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/health") == .v1ModelsHealth)
    }

    @Test("GET /models still routes to existing .models")
    func modelsRouteUnchanged() {
        #expect(Router.route(method: .GET, path: "/models") == .models)
    }

    // MARK: - Models local/remote routes

    @Test("GET /models/local routes to v1ModelsLocalGet")
    func modelsLocalGetRoute() {
        #expect(Router.route(method: .GET, path: "/models/local") == .v1ModelsLocalGet)
    }

    @Test("GET /models/local/health routes to v1ModelsLocalHealth")
    func modelsLocalHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/local/health") == .v1ModelsLocalHealth)
    }

    @Test("GET /models/remote routes to v1ModelsRemoteGet")
    func modelsRemoteGetRoute() {
        #expect(Router.route(method: .GET, path: "/models/remote") == .v1ModelsRemoteGet)
    }

    @Test("GET /models/remote/health routes to v1ModelsRemoteHealth")
    func modelsRemoteHealthRoute() {
        #expect(Router.route(method: .GET, path: "/models/remote/health") == .v1ModelsRemoteHealth)
    }

    @Test("POST /models/unload routes to v1ModelsUnload")
    func modelsUnloadRoute() {
        #expect(Router.route(method: .POST, path: "/models/unload") == .v1ModelsUnload)
        #expect(Router.route(method: .GET, path: "/models/unload") == .notFound)
    }

    @Test("POST /v1/models/unload round-trips through normalize")
    func modelsUnloadNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/unload")
        #expect(Router.route(method: .POST, path: path) == .v1ModelsUnload)
    }

    @Test("GET /providers/{name}/models routes percent-encoded names")
    func providerModelsPercentEncodedRoute() {
        #expect(
            Router.route(method: .GET, path: "/providers/Command%20Code/models")
                == .v1ProviderModelsGet(name: "Command Code")
        )
        #expect(
            Router.route(
                method: .GET,
                path: Router.normalize("/v1/providers/Command%20Code/models")
            ) == .v1ProviderModelsGet(name: "Command Code")
        )
    }

    @Test("GET /providers/{name}/models routes to v1ProviderModelsGet")
    func providerModelsRoute() {
        #expect(Router
            .route(method: .GET, path: "/providers/Openrouter/models") == .v1ProviderModelsGet(name: "Openrouter"))
    }

    @Test("GET /v1/models/local round-trips through normalize")
    func modelsLocalNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/local")
        #expect(Router.route(method: .GET, path: path) == .v1ModelsLocalGet)
    }

    @Test("GET /v1/models/remote round-trips through normalize")
    func modelsRemoteNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/remote")
        #expect(Router.route(method: .GET, path: path) == .v1ModelsRemoteGet)
    }

    // MARK: - MCP servers routes

    @Test("GET /mcp/servers routes to v1MCPServersGet")
    func mcpServersGetRoute() {
        #expect(Router.route(method: .GET, path: "/mcp/servers") == .v1MCPServersGet)
    }

    @Test("POST /mcp/servers routes to v1MCPServersUpsert")
    func mcpServersUpsertRoute() {
        #expect(Router.route(method: .POST, path: "/mcp/servers") == .v1MCPServersUpsert)
    }

    @Test("DELETE /mcp/servers/myserver routes to v1MCPServersDelete(name:myserver)")
    func mcpServersDeleteRoute() {
        #expect(Router.route(method: .DELETE, path: "/mcp/servers/myserver") == .v1MCPServersDelete(name: "myserver"))
    }

    @Test("GET /mcp/servers/myserver/health routes to v1MCPServerHealth")
    func mcpServerHealthRoute() {
        #expect(Router
            .route(method: .GET, path: "/mcp/servers/myserver/health") == .v1MCPServerHealth(name: "myserver"))
    }

    // MARK: - Full URL round-trips through normalize then route

    @Test("POST /v1/shutdown round-trips through normalize")
    func shutdownNormalizeRoundTrip() {
        let path = Router.normalize("/v1/shutdown")
        #expect(Router.route(method: .POST, path: path) == .v1Shutdown)
    }

    @Test("GET /v1/settings round-trips through normalize")
    func settingsNormalizeRoundTrip() {
        let path = Router.normalize("/v1/settings")
        #expect(Router.route(method: .GET, path: path) == .v1SettingsGet)
    }

    @Test("GET /v1/providers round-trips through normalize")
    func providersNormalizeRoundTrip() {
        let path = Router.normalize("/v1/providers")
        #expect(Router.route(method: .GET, path: path) == .v1ProvidersGet)
    }

    @Test("GET /v1/models/health round-trips through normalize")
    func modelsHealthNormalizeRoundTrip() {
        let path = Router.normalize("/v1/models/health")
        #expect(Router.route(method: .GET, path: path) == .v1ModelsHealth)
    }

    @Test("GET /v1/mcp/servers round-trips through normalize")
    func mcpServersNormalizeRoundTrip() {
        let path = Router.normalize("/v1/mcp/servers")
        #expect(Router.route(method: .GET, path: path) == .v1MCPServersGet)
    }

    // MARK: - Percent-encoded names

    @Test("GET /mcp/servers/Apple%20Notes/health routes to v1MCPServerHealth with decoded name")
    func mcpServerHealthPercentEncoded() {
        #expect(Router
            .route(method: .GET, path: "/mcp/servers/Apple%20Notes/health") == .v1MCPServerHealth(name: "Apple Notes"))
    }

    @Test("DELETE /mcp/servers/Apple%20Notes routes to v1MCPServersDelete with decoded name")
    func mcpServersDeletePercentEncoded() {
        #expect(Router
            .route(method: .DELETE, path: "/mcp/servers/Apple%20Notes") == .v1MCPServersDelete(name: "Apple Notes"))
    }

    @Test("GET /providers/My%20Provider/health routes to v1ProviderHealth with decoded name")
    func providerHealthPercentEncoded() {
        #expect(Router
            .route(method: .GET, path: "/providers/My%20Provider/health") == .v1ProviderHealth(name: "My Provider"))
    }

    @Test("DELETE /providers/My%20Provider routes to v1ProvidersDelete with decoded name")
    func providersDeletePercentEncoded() {
        #expect(Router
            .route(method: .DELETE, path: "/providers/My%20Provider") == .v1ProvidersDelete(name: "My Provider"))
    }
}
