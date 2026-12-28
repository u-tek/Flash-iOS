/*
 * ProfileWall.swift — the web view a profile's page or script is in. What's written there can't
 * reach the internet, whatever it tries (PageWall says how); this is where that's put in place.
 */

import Network
import WebKit
import HubKit

@MainActor
enum ProfileWall {
    /// What `bridge` hands it is all it has.
    static func configuration(_ bridge: ProfileBridge, card: Bool) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration(), data = WKWebsiteDataStore.nonPersistent()
        // should anything get past the policy: the only way out is a proxy that isn't there
        data.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 9))]
        config.websiteDataStore = data
        config.allowsInlineMediaPlayback = true
        let ucc = config.userContentController
        ucc.addUserScript(WKUserScript(source: PageWall.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        ucc.addUserScript(WKUserScript(source: PageWall.watch, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: WKContentWorld.world(name: "wall")))
        ucc.add(bridge, contentWorld: .page, name: "hub")
        for js in [ArtifactBridge.script, PageData.script(isCard: card)] { ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)) }
        return config
    }

    /// Nowhere to go: links, forms and scripts that try stay where they are. (A web view doesn't
    /// hold on to it, so it's always there.)
    static let guardian = Guardian()

    @MainActor final class Guardian: NSObject, WKNavigationDelegate {
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
            PageWall.mayOpen(a.request.url?.absoluteString) ? .allow : .cancel
        }
    }
}
