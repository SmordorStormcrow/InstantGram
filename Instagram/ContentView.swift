import SwiftUI
import WebKit

struct ContentView: View {
    @ObservedObject private var store = WebViewStore.shared
    @ObservedObject private var viewer = StoryViewerState.shared
    @State private var selection: AppTab = .messages

    var body: some View {
        TabView(selection: Binding(
            get: { selection },
            set: { tapped in
                // Tapping the tab you're already on takes it back to its start page.
                if tapped == selection {
                    if tapped == .more { store.settingsHomeTap += 1 } else { store.goHome(tapped) }
                }
                selection = tapped
            }
        )) {
            WebPage(tab: .messages)
                .ignoresSafeArea(.container, edges: store.fullScreen ? .bottom : [])
                .toolbar(store.fullScreen ? .hidden : .visible, for: .tabBar)
                .tabItem { Label("Messages", systemImage: "bubble.left.and.bubble.right") }
                .tag(AppTab.messages)

            FollowingTab()
                .ignoresSafeArea(.container, edges: store.fullScreen ? .bottom : [])
                .toolbar(store.fullScreen ? .hidden : .visible, for: .tabBar)
                .tabItem { Label("Following", systemImage: "person.2") }
                .tag(AppTab.following)

            MoreView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.more)
        }
        .tint(.primary)   // selected tab: black in light mode, white in dark mode
        .id(store.generation)
        .sheet(item: $viewer.link, onDismiss: { StoryViewerState.shared.didClose() }) { link in
            StoryViewer(link: link)
        }
    }
}

/// Following: Kept's header (search and +), the Stories row, then your chronological feed.
struct FollowingTab: View {
    @ObservedObject private var chrome = FollowingChrome.shared
    @ObservedObject private var strip = StoryStripState.shared
    @State private var sheet: MorePage?
    @State private var showPicker = false

    private var showStrip: Bool { chrome.atHome && chrome.atTop && !strip.failed }

    var body: some View {
        VStack(spacing: 0) {
            if chrome.atHome {
                header
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if showStrip {
                StoryStrip()
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if chrome.atHome { Divider() }
            WebPage(tab: .following)
        }
        .animation(.easeInOut(duration: 0.2), value: showStrip)
        .animation(.easeInOut(duration: 0.2), value: chrome.atHome)
        .sheet(item: $sheet) { page in WebSheet(page: page) }
        .sheet(isPresented: $showPicker) {
            MediaPicker { result in
                showPicker = false
                guard case .picked(let media) = result else {
                    if case .failed = result { sheet = .create }
                    return
                }
                WebViewStore.shared.attachToNewPost(media) { ok in
                    // If Instagram's upload box wasn't found, fall back to Instagram's own + button.
                    if !ok {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(400))
                            sheet = .create
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            // Create the Stories row as soon as the tab is first shown.
            _ = WebViewStore.shared.webView(for: .stories)
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            Text("Following")
                .font(.title2.bold())
            Spacer()
            Button { sheet = .search } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("Search")
            Button { showPicker = true } label: {
                Image(systemName: "plus.app")
            }
            .accessibilityLabel("New post")
        }
        .font(.title3)
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// Instagram's Stories row, cut out of its home page. Grey circles show until it has loaded.
struct StoryStrip: View {
    @ObservedObject private var strip = StoryStripState.shared

    var body: some View {
        WebTab(tab: .stories)
            // The page gets a full-height window (so Instagram lays it out normally);
            // only the top, where the row is pinned, is shown.
            .frame(height: 900)
            .frame(height: strip.height, alignment: .top)
            .clipped()
            .overlay {
                if !strip.ready {
                    placeholder.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: strip.ready)
            .task(id: strip.ready) {
                // If the row hasn't appeared after 8 seconds, hide the strip instead of waiting forever.
                guard !strip.ready else { return }
                try? await Task.sleep(for: .seconds(8))
                if !strip.ready { strip.failed = true }
            }
    }

    private var placeholder: some View {
        ZStack(alignment: .leading) {
            Color(.systemBackground)
            HStack(spacing: 14) {
                ForEach(0..<6, id: \.self) { _ in
                    Circle()
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 64, height: 64)
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

/// A story, full screen. Swipe the sheet down, or use Instagram's own close button.
struct StoryViewer: View {
    let link: StoryLink
    var body: some View {
        WebPage(tab: .storyViewer)
            .ignoresSafeArea(edges: .bottom)
            .presentationDragIndicator(.visible)
            .onAppear {
                WebViewStore.shared.open(link.url.absoluteString, in: .storyViewer)
            }
    }
}

/// An Instagram page with a loading circle over it until it's ready,
/// and a "Try again" screen if it couldn't load.
struct WebPage: View {
    let tab: AppTab
    @ObservedObject private var load = LoadState.shared

    var body: some View {
        WebTab(tab: tab)
            .overlay {
                if load.failed.contains(tab) {
                    failedView
                } else if load.isCovered(tab) {
                    ZStack { Color(.systemBackground); ProgressView() }
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.1), value: load.isCovered(tab))
    }

    private var failedView: some View {
        ZStack {
            Color(.systemBackground)
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Couldn\u{2019}t load Instagram")
                    .font(.headline)
                Text("Check your connection and try again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Try again") {
                    let view = WebViewStore.shared.webView(for: tab)
                    if view.url == nil { view.load(URLRequest(url: tab.homeURL)) } else { view.reload() }
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            .padding()
        }
    }
}

struct WebTab: UIViewRepresentable {
    let tab: AppTab

    func makeUIView(context: Context) -> WKWebView {
        WebViewStore.shared.webView(for: tab)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
