import SwiftUI
import WebKit

/// Only the local renderer uses WebKit. The transcript displays a native image.
struct Diagram: View {
    let source: String
    @Environment(\.colorScheme) private var scheme
    @State private var picture: UIImage?
    @State private var failure: String?
    @State private var actual = false
    @State private var showCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let picture {
                HStack {
                    if !showCode {
                        Button(actual ? "Fit" : "Actual size") { actual.toggle() }
                            .accessibilityIdentifier("ios-diagram-size")
                        CopyButton(value: source, kind: "diagram source")
                    }
                    Spacer()
                    Button(showCode ? "Diagram" : "Source") { showCode.toggle() }
                        .accessibilityIdentifier("ios-diagram-toggle")
                }.font(.subheadline).buttonStyle(.borderless)
                if !showCode {
                    if actual {
                        ScrollView([.horizontal, .vertical]) { Image(uiImage: picture) }
                            .frame(height: min(440, picture.size.height))
                    } else {
                        Image(uiImage: picture).resizable().scaledToFit()
                    }
                }
            } else if failure == nil {
                ProgressView("Drawing diagram…")
            }
            if showCode || failure != nil {
                CodePanel(language: "mermaid", source: source)
            }
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("ios-diagram-error")
            }
        }
        .task(id: Render(source: source, dark: scheme == .dark)) {
            picture = nil
            failure = nil
            do {
                let result = try await Render(source: source, dark: scheme == .dark).image()
                if !Task.isCancelled { picture = result }
            } catch {
                if !Task.isCancelled { failure = "Could not draw diagram. " + error.localizedDescription }
            }
        }
    }

    private struct Render: Equatable {
        let source: String
        let dark: Bool
        @MainActor static let cache: NSCache<NSString, UIImage> = {
            let cache = NSCache<NSString, UIImage>()
            cache.totalCostLimit = 24 * 1024 * 1024
            return cache
        }()

        @MainActor func image() async throws -> UIImage {
            let key = ((dark ? "dark:" : "light:") + source) as NSString
            if let image = Self.cache.object(forKey: key) { return image }
            guard source.utf8.count <= 50_000 else { throw CocoaError(.fileReadTooLarge) }
            guard let url = Bundle.main.url(forResource: "mermaid.min", withExtension: "js") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 640), configuration: config)
            defer { web.stopLoading() }
            // No base URL, host cookies, workspace access, script handlers or network.
            // Pass untrusted input as a JS argument, never as HTML or executable source.
            let bootstrap = """
            const policy = document.createElement("meta");
            policy.httpEquiv = "Content-Security-Policy";
            policy.content = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'";
            const viewport = document.createElement("meta");
            viewport.name = "viewport";
            viewport.content = "width=device-width, initial-scale=1";
            document.head.append(policy, viewport);
            document.body.style.margin = "0";
            """
            let library = try String(contentsOf: url, encoding: .utf8)
            _ = try await web.evaluateJavaScript(bootstrap + "\n" + library + "\nvoid 0;", in: nil, contentWorld: .defaultClient)
            try Task.checkCancellation()
            let result = try await web.callAsyncJavaScript("""
                mermaid.initialize({startOnLoad:false, securityLevel:'strict', theme:dark?'dark':'default',
                  suppressErrorRendering:true, maxTextSize:50000, maxEdges:500, htmlLabels:false,
                  secure:['secure','securityLevel','startOnLoad','maxTextSize','maxEdges','suppressErrorRendering','htmlLabels']});
                if (!(await mermaid.parse(source, {suppressErrors:true}))) return null;
                const {svg} = await mermaid.render('diagram',source);
                const doc = new DOMParser().parseFromString(svg,'image/svg+xml');
                const root = doc.documentElement;
                if (root.localName !== 'svg') return null;
                root.querySelectorAll('script,iframe,object,embed,animate,set').forEach(e=>e.remove());
                const {width,height} = root.viewBox.baseVal;
                if (!(width > 0 && height > 0)) return null;
                const scale = Math.min(1, 2048/width, 2048/height, Math.sqrt(2000000/(width*height)));
                root.style.maxWidth='none';
                root.setAttribute('width', Math.ceil(width*scale));
                root.setAttribute('height', Math.ceil(height*scale));
                document.body.replaceChildren(document.importNode(root,true));
                return [Math.ceil(width*scale), Math.ceil(height*scale)];
                """, arguments: ["source": source, "dark": dark], in: nil, contentWorld: .defaultClient)
            guard let sizes = result as? [NSNumber], sizes.count == 2 else {
                throw NSError(domain: "Diagram", code: 1, userInfo: [NSLocalizedDescriptionKey: "Check the Mermaid syntax."])
            }
            try Task.checkCancellation()
            let rect = CGRect(x: 0, y: 0, width: sizes[0].doubleValue, height: sizes[1].doubleValue)
            web.frame = rect
            web.isOpaque = false
            web.backgroundColor = .clear
            let snapshot = WKSnapshotConfiguration()
            snapshot.rect = rect
            let image = try await web.takeSnapshot(configuration: snapshot)
            if let pixels = image.cgImage {
                Self.cache.setObject(image, forKey: key, cost: pixels.bytesPerRow * pixels.height)
            }
            return image
        }
    }
}
