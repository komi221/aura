import SwiftUI

func fmt(_ s: TimeInterval) -> String {
    let n = max(0, Int(s))
    return String(format: "%d:%02d", n / 60, n % 60)
}

// MARK: - Building blocks
struct ArtView: View {
    var url: URL?
    var radius: CGFloat = 14
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) } }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct PlayerArt: View {
    @ObservedObject var p: Player
    var radius: CGFloat = 14
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let ui = p.art {
                    Image(uiImage: ui).resizable().scaledToFill()
                } else {
                    AsyncImage(url: p.artURL) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct SongRow: View {
    @EnvironmentObject var app: AppState
    let r: Resource
    let list: [Resource]
    var body: some View {
        Button { app.player.play(list, from: r) } label: {
            HStack(spacing: 14) {
                ArtView(url: r.art(160), radius: 8).frame(width: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.body.weight(.medium)).lineLimit(1)
                    Text(r.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct AlbumCard: View {
    @EnvironmentObject var app: AppState
    let r: Resource
    var body: some View {
        Button { app.player.play([r], from: r) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ArtView(url: r.art(480), radius: 18).frame(width: 168)
                    .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(r.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 168, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

struct AlbumShelf: View {
    let title: String
    let items: [Resource]
    var body: some View {
        Text(title).font(.title2.bold()).padding(.horizontal)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 16) { ForEach(items) { AlbumCard(r: $0) } }.padding(.horizontal)
        }
    }
}

// MARK: - Tabs
struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var songs: [Resource] = []
    @State private var albums: [Resource] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    AlbumShelf(title: "인기 앨범", items: albums)
                    Text("인기 곡").font(.title2.bold()).padding(.horizontal)
                    ForEach(songs) { SongRow(r: $0, list: songs).padding(.horizontal) }
                }
                .padding(.vertical).padding(.bottom, 130)
            }
            .navigationTitle("지금 듣기")
            .task { await load() }
        }
    }
    func load() async {
        guard songs.isEmpty else { return }
        let c: ChartResp? = try? await app.get(app.catalog("/charts"), ["types": "songs,albums", "limit": "20"])
        songs = c?.results["songs"]?.first?.data ?? []
        albums = c?.results["albums"]?.first?.data ?? []
    }
}

struct SearchView: View {
    @EnvironmentObject var app: AppState
    @State private var q = ""
    @State private var songs: [Resource] = []
    @State private var albums: [Resource] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if !albums.isEmpty { AlbumShelf(title: "앨범", items: albums) }
                    if !songs.isEmpty {
                        Text("곡").font(.title2.bold()).padding(.horizontal)
                        ForEach(songs) { SongRow(r: $0, list: songs).padding(.horizontal) }
                    }
                }
                .padding(.vertical).padding(.bottom, 130)
            }
            .navigationTitle("검색")
            .searchable(text: $q, prompt: "아티스트, 곡, 앨범")
            .task(id: q) { await search() }
        }
    }
    func search() async {
        let t = q.trimmed
        guard !t.isEmpty else { songs = []; albums = []; return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        let r: SearchResp? = try? await app.get(app.catalog("/search"), ["term": t, "types": "songs,albums", "limit": "15"])
        songs = r?.results["songs"]?.data ?? []
        albums = r?.results["albums"]?.data ?? []
    }
}

struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @State private var items: [Resource] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.offset) { SongRow(r: $0.element, list: items).padding(.horizontal) }
                }
                .padding(.vertical).padding(.bottom, 130)
            }
            .navigationTitle("최근 재생")
            .toolbar { Button("연결 해제") { app.signOut() } }
            .task {
                let p: Page? = try? await app.get("/v1/me/recent/played/tracks", ["limit": "30"])
                items = p?.data ?? []
            }
        }
    }
}

// MARK: - Player UI
struct PlayerOverlay: View {
    @ObservedObject var p: Player
    @Namespace private var ns
    @State private var open = false
    var body: some View {
        ZStack(alignment: .bottom) {
            if open {
                NowPlayingView(p: p, ns: ns, open: $open).transition(.move(edge: .bottom))
            } else if p.hasItem {
                MiniPlayer(p: p, ns: ns, open: $open).padding(.horizontal, 12).padding(.bottom, 58)
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: open)
    }
}

struct MiniPlayer: View {
    @ObservedObject var p: Player
    var ns: Namespace.ID
    @Binding var open: Bool
    var body: some View {
        HStack(spacing: 12) {
            PlayerArt(p: p, radius: 8).frame(width: 44).matchedGeometryEffect(id: "art", in: ns)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(p.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { p.toggle() } label: { Image(systemName: p.playing ? "pause.fill" : "play.fill").font(.title3) }
            Button { p.next() } label: { Image(systemName: "forward.fill").font(.title3) }
        }
        .buttonStyle(.plain)
        .padding(8).padding(.trailing, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .contentShape(Rectangle())
        .onTapGesture { open = true }
    }
}

struct NowPlayingView: View {
    @ObservedObject var p: Player
    var ns: Namespace.ID
    @Binding var open: Bool
    var body: some View {
        ZStack {
            Color.clear
                .overlay { PlayerArt(p: p, radius: 0).scaleEffect(3).blur(radius: 70) }
                .clipped()
                .overlay(Color.black.opacity(0.45))
                .ignoresSafeArea()
            VStack(spacing: 26) {
                Capsule().fill(.white.opacity(0.35)).frame(width: 38, height: 5).padding(.top, 8)
                Spacer(minLength: 0)
                PlayerArt(p: p, radius: 24)
                    .padding(.horizontal, 28)
                    .matchedGeometryEffect(id: "art", in: ns)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
                    .scaleEffect(p.playing ? 1 : 0.86)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: p.playing)
                VStack(spacing: 4) {
                    Text(p.title).font(.title2.bold()).lineLimit(1)
                    Text(p.artist).font(.body).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                .padding(.horizontal, 28)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let d = p.duration
                    let t = min(p.time, d)
                    VStack(spacing: 4) {
                        Slider(value: Binding(get: { t }, set: { p.mp.currentPlaybackTime = $0 }), in: 0...d).tint(.white)
                        HStack {
                            Text(fmt(t)); Spacer(); Text("-" + fmt(d - t))
                        }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .padding(.horizontal, 28)
                HStack(spacing: 52) {
                    Button { p.prev() } label: { Image(systemName: "backward.fill").font(.system(size: 30)) }
                    Button { p.toggle() } label: {
                        Image(systemName: p.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 46))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    Button { p.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)) }
                }
                .foregroundStyle(.white).buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .gesture(DragGesture().onEnded { if $0.translation.height > 120 { open = false } })
    }
}

// MARK: - 첫 연결 화면
struct SetupView: View {
    @EnvironmentObject var app: AppState
    @State private var team = ""
    @State private var key = ""
    @State private var p8 = ""
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.32, green: 0.05, blue: 0.20), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Aura").font(.system(size: 46, weight: .bold, design: .rounded)).padding(.top, 40)
                    Text("MusicKit 키로 개발자 토큰을 이 기기 안에서 만들어요. 키는 저장하지 않고 토큰만 보관합니다.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                    field("Team ID", $team)
                    field("Key ID", $key)
                    TextEditor(text: $p8)
                        .font(.caption.monospaced())
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .frame(height: 140).padding(10)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if p8.isEmpty {
                                Text(".p8 파일 내용을 붙여넣기").font(.callout).foregroundStyle(.white.opacity(0.35)).padding(18)
                                    .allowsHitTesting(false)
                            }
                        }
                    Button {
                        Task { await app.connect(team: team, key: key, p8: p8) }
                    } label: {
                        Text(app.busy ? "연결 중…" : "Apple Music 연결").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(app.busy || team.isEmpty || key.isEmpty || p8.isEmpty)
                    if let e = app.error { Text(e).font(.footnote).foregroundStyle(.red) }
                }
                .padding(24)
            }
        }
    }
    private func field(_ t: String, _ b: Binding<String>) -> some View {
        TextField(t, text: b)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(14)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
