import SwiftUI
import WebKit
import Combine
import Darwin
import CoreNFC
import UserNotifications
import WidgetKit
import ActivityKit
import StoreKit
import WatchConnectivity
import AVKit
import AVFoundation
import Security
#if canImport(CSSH)
import CSSH
#endif

// MARK: - WebView
struct WebView: UIViewRepresentable {
    let url: URL
    var fitWidth: Bool = false
    // Rotates ONLY the <video> element inside the page (not buttons/controls) —
    // used for the manual camera rotation of WebRTC streams.
    var videoRotation: Int = 0
    /// Camera tiles: no white page while the stream loads or the printer is
    /// unreachable — the view is see-through and the tile's dark placeholder
    /// shows until the stream page draws itself.
    var transparent: Bool = false
    /// The page loaded (true) or failed (false).
    var onLoad: ((Bool) -> Void)? = nil
    /// Raised → the page is loaded again (camera tiles: printer back online).
    var reloadToken: Int = 0
    /// Camera tiles: the app's tap-to-pause instead of WebKit's player controls.
    var appControls: Bool = false
    /// Raised → play/pause the page's video (the camera tile's tap).
    var toggleToken: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func applyVideoRotation(_ webView: WKWebView, degrees: Int, appControls: Bool = false) {
        let deg = ((degrees % 360) + 360) % 360
        // Own controls (tap = play/pause) instead of WebKit's: also for the
        // dashboard's camera tiles, where WebKit's player kept the finger and
        // a swipe on the picture did not scroll the page.
        let custom = deg != 0 || appControls
        let odd = deg % 180 != 0
        // 16:9 tile: a 90°/270° video must shrink to fit its swapped axes
        let scale = odd ? " scale(0.5625)" : ""
        // The visible player UI ("Liveübertragung", AirPlay, pause …) are
        // WebKit's NATIVE video controls — they are glued to the <video>
        // element and would rotate along with it. So while a rotation is
        // active we hide the controls and keep the stream playing; without
        // rotation everything stays stock.
        // iPhone Duo standing on its outer display: the picture fills the whole
        // screen — the video covers its area (edges cut off) instead of
        // leaving an empty band where its aspect differs.
        let cover = MainActor.assumeIsolated { DuoState.shared.standing }
        let css = (deg == 0 ? "" : "video{transform:rotate(\(deg)deg)\(scale) !important;}")
            + (custom ? "video::-webkit-media-controls{display:none !important;}" : "")
            + (cover ? "html,body{margin:0 !important;overflow:hidden !important;background:#000 !important;}video{position:fixed !important;top:0 !important;left:0 !important;width:100vw !important;height:100vh !important;object-fit:cover !important;}" : "")
        let js = """
        (function(){
            var st = document.getElementById('pm-video-rot');
            if (!st) { st = document.createElement('style'); st.id = 'pm-video-rot'; document.head.appendChild(st); }
            st.textContent = '\(css)';
            window.__pmApplyRot = function(){
                document.querySelectorAll('video').forEach(function(v){
                    if (!\(custom)) { v.controls = true; }
                    else {
                        v.controls = false;
                        v.muted = true;
                        v.setAttribute('playsinline','');
                    }
                });
            };
            // Rotated video: the native controls are hidden (they'd rotate along
            // with the video), so provide an upright replacement — tapping the
            // video toggles play/pause, a centered play icon shows while paused.
            var ctl = document.getElementById('pm-ctl');
            if (!\(custom)) {
                if (ctl) { ctl.remove(); }
            } else if (!ctl) {
                ctl = document.createElement('div');
                ctl.id = 'pm-ctl';
                ctl.style.cssText = 'position:fixed;top:0;left:0;right:0;bottom:0;display:flex;align-items:center;justify-content:center;z-index:2147483647;cursor:pointer;background:transparent';
                ctl.innerHTML = '<div id="pm-ctl-ico" style="width:64px;height:64px;border-radius:50%;background:rgba(0,0,0,.55);display:none;align-items:center;justify-content:center;pointer-events:none"><svg width="28" height="28" viewBox="0 0 24 24" fill="white"><path d="M8 5v14l11-7z"/></svg></div>';
                document.body.appendChild(ctl);
                var upd = function(){
                    var v = document.querySelector('video');
                    var ico = document.getElementById('pm-ctl-ico');
                    if (!v || !ico) return;
                    ico.style.display = v.paused ? 'flex' : 'none';
                };
                ctl.addEventListener('click', function(){
                    var v = document.querySelector('video');
                    if (!v) return;
                    if (v.paused) { v.play().catch(function(){}); } else { v.pause(); }
                    setTimeout(upd, 60);
                });
                document.addEventListener('play', upd, true);
                document.addEventListener('pause', upd, true);
                setInterval(upd, 1000);
            }
            // WebRTC players attach their <video> after page load — re-apply
            // whenever the DOM changes.
            if (!window.__pmRotObs) {
                window.__pmRotObs = new MutationObserver(function(){ window.__pmApplyRot(); });
                window.__pmRotObs.observe(document.documentElement, {childList: true, subtree: true});
            }
            window.__pmApplyRot();
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if fitWidth {
            // The printer-screen page (paxx12 screen-apps) shows a frame counter
            // in its top-right corner (#status), right over the printer's own
            // status icons. Hidden in the tile; the page itself is untouched.
            let css = "#status{display:none !important}"
            let js = "var s=document.createElement('style');s.textContent='\(css)';document.documentElement.appendChild(s);"
            config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        if transparent {
            webView.isOpaque = false
            webView.backgroundColor = .clear
            webView.scrollView.backgroundColor = .clear
            webView.underPageBackgroundColor = .clear
        }
        if fitWidth {
            webView.scrollView.isScrollEnabled = false
            webView.scrollView.contentInsetAdjustmentBehavior = .never
        } else if appControls {
            // A camera picture never shifts by the safe area — over the whole
            // screen (iPhone Duo standing) it left empty bands at the edges.
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            // Camera tiles: the web view takes no touches at all. WebKit held
            // every touch on it (to ask the page first), so a swipe that
            // started on the picture never scrolled the dashboard. A tap on
            // the tile is handled by the app (`toggleToken`: play/pause).
            webView.isUserInteractionEnabled = false
            webView.scrollView.isScrollEnabled = false
        } else {
            webView.allowsBackForwardNavigationGestures = true
        }
        context.coordinator.loadedURL = url
        context.coordinator.videoRotation = videoRotation
        context.coordinator.onLoad = onLoad
        context.coordinator.retryOnFail = transparent
        context.coordinator.appControls = appControls
        context.coordinator.toggleToken = toggleToken
        context.coordinator.reloadToken = reloadToken
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        // Only reload if the URL actually changed to avoid interrupting WebRTC streams
        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            webView.load(URLRequest(url: url))
        }
        if context.coordinator.reloadToken != reloadToken {
            context.coordinator.reloadToken = reloadToken
            webView.load(URLRequest(url: url))
        }
        let cover = DuoState.shared.standing
        if context.coordinator.videoRotation != videoRotation || context.coordinator.cover != cover {
            context.coordinator.videoRotation = videoRotation
            context.coordinator.cover = cover
            WebView.applyVideoRotation(webView, degrees: videoRotation, appControls: appControls)
        }
        if context.coordinator.toggleToken != toggleToken {
            context.coordinator.toggleToken = toggleToken
            webView.evaluateJavaScript("(function(){var v=document.querySelector('video');if(!v)return;if(v.paused){v.play().catch(function(){})}else{v.pause()}})()", completionHandler: nil)
        }
    }

    class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        var videoRotation: Int = 0
        /// Video fills its area (Duo standing) — see applyVideoRotation.
        var cover = false
        var onLoad: ((Bool) -> Void)?
        /// Camera tiles: a stream page that could not load (printer still off,
        /// bad Wi-Fi) is tried again every few seconds — it stayed on
        /// "connecting" until the app was reopened.
        var retryOnFail = false
        var reloadToken = 0
        var appControls = false
        var toggleToken = 0

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }

        private func failed(_ webView: WKWebView, _ error: Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }   // a newer load replaced it
            onLoad?(false)
            guard retryOnFail else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak webView] in
                guard let self, let webView, webView.window != nil, !webView.isLoading, let url = self.loadedURL else { return }
                webView.load(URLRequest(url: url))
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoad?(true)
            // Re-apply the video-only rotation after every page load
            if videoRotation != 0 || appControls {
                WebView.applyVideoRotation(webView, degrees: videoRotation, appControls: appControls)
            }
            guard webView.scrollView.isScrollEnabled == false else { return }
            let js = """
            (function() {
                var s = document.createElement('style');
                s.textContent = 'html, body { margin: 0 !important; padding: 0 !important; }';
                document.head.appendChild(s);
                var sw = document.documentElement.scrollWidth;
                var vw = window.innerWidth;
                if (sw > 0 && vw > 0 && Math.abs(sw - vw) > 2) {
                    document.documentElement.style.zoom = (vw / sw);
                }
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}

// MARK: - Camera full screen

struct FullscreenCam: Identifiable {
    let url: URL
    let rotation: Int
    var id: String { url.absoluteString }
}

/// A camera on the whole screen, with WebKit's own player controls.
struct CameraFullscreenView: View {
    let cam: FullscreenCam
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            WebView(url: cam.url, videoRotation: cam.rotation, transparent: true)
                .ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .padding(12).background(Circle().fill(Color.black.opacity(0.5)))
            }
            .padding(16)
            .accessibilityLabel(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij"))
        }
        .statusBar(hidden: true)
    }
}

// MARK: - FullscreenWebView
struct FullscreenWebView: View {
    let url: URL
    @State private var isFullscreen = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            WebView(url: url).ignoresSafeArea(isFullscreen ? .all : [])
            Button(action: {
                withAnimation(.easeInOut(duration: 0.3)) { isFullscreen.toggle() }
            }) {
                Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white).padding(10)
                    .background(Color.black.opacity(0.5)).clipShape(Circle())
            }
            .padding(isFullscreen ? 16 : 12)
        }
        .statusBar(hidden: isFullscreen)
    }
}
