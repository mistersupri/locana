import SwiftUI
import PhotosUI
import LocanaKit

// MARK: appearance

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: return "Match phone"; case .light: return "Light"; case .dark: return "Dark" } }
    var scheme: ColorScheme? { switch self { case .system: return nil; case .light: return .light; case .dark: return .dark } }
}

struct AppearanceCard: View {
    @AppStorage("appearance") private var raw = AppearanceChoice.system.rawValue
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Appearance").font(.body(16, weight: .heavy)).foregroundStyle(Palette.ink)
            Picker("Appearance", selection: $raw) { ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0.rawValue) } }.pickerStyle(.segmented)
        }.padding(14).card(radius: 20)
    }
}

// MARK: profile photo

enum PhotoPrep {
    static let side: CGFloat = 384
    /// Centre-crops to a square, scales to 384 px and encodes a small JPEG.
    static func jpeg(from data: Data) -> Data? {
        guard let src = UIImage(data: data) else { return nil }
        let s = min(src.size.width, src.size.height)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { _ in
            let scale = side / s
            let w = src.size.width * scale, h = src.size.height * scale
            src.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        return out.jpegData(compressionQuality: 0.85)
    }
}

struct PhotoSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var picked: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Profile photo").font(.body(13, weight: .bold)).foregroundStyle(Palette.ink2)
            HStack(spacing: 12) {
                if let me = model.me { AvatarView(name: me.profile.displayName, avatarKey: me.profile.avatarKey, userId: me.id, photoVersion: me.profile.avatarPhotoVersion, frameKey: me.profile.avatarFrameKey, size: 64) }
                PhotosPicker(selection: $picked, matching: .images) { Text(busy ? "Uploading…" : "Choose photo").font(.body(14, weight: .heavy)) }.buttonStyle(.chunky(.secondary, compact: true)).disabled(busy)
                if model.me?.profile.avatarPhotoVersion != nil { Button("Remove") { Task { await remove() } }.font(.body(14, weight: .heavy)).foregroundStyle(Palette.onCoral).disabled(busy) }
            }
            if let error { Text(error).font(.body(13, weight: .semibold)).foregroundStyle(Palette.onCoral) }
        }
        .onChange(of: picked) { _, item in guard let item else { return }; Task { await upload(item) } }
    }

    private func upload(_ item: PhotosPickerItem) async {
        busy = true; error = nil
        defer { busy = false; picked = nil }
        guard let data = try? await item.loadTransferable(type: Data.self), let jpeg = PhotoPrep.jpeg(from: data) else { error = "That photo could not be read."; return }
        do { _ = try await model.api.uploadPhoto(jpeg: jpeg); await model.refreshMe(); await model.loadSelected() }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't upload the photo" }
    }

    private func remove() async {
        busy = true; defer { busy = false }
        do { try await model.api.removePhoto(); await model.refreshMe(); await model.loadSelected() }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't remove the photo" }
    }
}

// MARK: rankings

@MainActor
final class BoardModel: ObservableObject {
    @Published var board: LeaderboardDto?
    @Published var loading = true
    @Published var error: String?
    func load(_ api: APIClient, scope: String, metric: String, period: String, circleId: String?) async {
        loading = true; error = nil
        do { board = try await api.leaderboard(scope: scope, metric: metric, period: period, circleId: scope == "circle" ? circleId : nil) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't load the ranking" }
        loading = false
    }
}

struct LeaderboardView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var vm = BoardModel()
    @State private var scope = "friends"
    @State private var metric = "xp"
    @State private var period = "week"

    var body: some View {
        ScreenScaffold(title: "Rankings") {
            Picker("Scope", selection: $scope) { Text("Friends").tag("friends"); Text("Circle").tag("circle"); Text("Everyone").tag("global") }.pickerStyle(.segmented)
            Picker("Metric", selection: $metric) { Text("XP").tag("xp"); Text("Tiles").tag("tiles"); Text("Quests").tag("quests") }.pickerStyle(.segmented)
            Picker("Period", selection: $period) { Text("This week").tag("week"); Text("Season").tag("season") }.pickerStyle(.segmented)
            if vm.loading && vm.board == nil { LoadingView() }
            else if let e = vm.error { ErrorView(message: e) { Task { await reload() } } }
            else if let b = vm.board {
                if b.me.optedOut { Pill(text: "You are hidden from rankings. Turn them on in Privacy.", bg: Palette.skySoft, fg: Palette.onSky) }
                if b.entries.isEmpty { EmptyStateView(title: "Nobody here yet", message: "Walk, explore and finish quests to get on the board.", illustration: "trophy") }
                ForEach(b.entries) { e in
                    HStack(spacing: 12) {
                        Text("\(e.rank)").font(.display(18)).foregroundStyle(e.rank <= 3 ? Palette.primary : Palette.ink2).frame(width: 30)
                        AvatarView(name: e.name, avatarKey: e.avatarKey, size: 42)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name + (e.isMe ? " (you)" : "")).font(.body(15, weight: .heavy)).foregroundStyle(Palette.ink).lineLimit(1)
                            Text("Level \(e.level)").font(.body(12)).foregroundStyle(Palette.ink2)
                        }
                        Spacer()
                        Text("\(e.score)").font(.display(18)).foregroundStyle(Palette.ink)
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(e.isMe ? Palette.primarySoft : Palette.card))
                }
                if let r = b.me.rank, !b.entries.contains(where: { $0.isMe }) {
                    Text("You are #\(r) with \(b.me.score).").font(.body(13, weight: .bold)).foregroundStyle(Palette.ink2)
                }
            }
        }
        .task(id: "\(scope)-\(metric)-\(period)") { await reload() }
    }

    private func reload() async { await vm.load(model.api, scope: scope, metric: metric, period: period, circleId: model.selectedCircleId) }
}

// MARK: activity feed

@MainActor
final class FeedModel: ObservableObject {
    @Published var items: [FeedItemDto] = []
    @Published var cursor: String?
    @Published var loading = true
    @Published var error: String?

    func load(_ api: APIClient, circleId: String, more: Bool = false) async {
        if !more { loading = true; error = nil }
        do {
            let page = try await api.feed(circleId: circleId, cursor: more ? cursor : nil)
            items = more ? items + page.items : page.items
            cursor = page.nextCursor
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't load the activity" }
        loading = false
    }

    func react(_ api: APIClient, item: FeedItemDto, emoji: String) async {
        let removing = item.myReaction == emoji
        try? await api.react(itemId: item.id, emoji: removing ? nil : emoji)
        if let id = model_selected { await load(api, circleId: id) }
    }
    var model_selected: String?
}

struct FeedView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var vm = FeedModel()
    private let glyphs: [(String, String)] = [("clap", "👏"), ("fire", "🔥"), ("heart", "❤️"), ("wow", "😮"), ("laugh", "😄")]

    var body: some View {
        ScreenScaffold(title: "Activity") {
            if vm.loading && vm.items.isEmpty { LoadingView() }
            else if let e = vm.error { ErrorView(message: e) { Task { await reload() } } }
            else if vm.items.isEmpty { EmptyStateView(title: "Quiet so far", message: "Arrivals, level ups and finished quests from your circle show up here.", illustration: "friends") }
            else {
                ForEach(vm.items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            AvatarView(name: item.actor.displayName, avatarKey: item.actor.avatarKey, size: 38)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(FeedText.text(item)).font(.body(14, weight: .bold)).foregroundStyle(Palette.ink)
                                if let ms = Iso.ms(item.createdAt) { Text(Freshness.ageLabel(recordedAtMs: ms, nowMs: Int64(Date().timeIntervalSince1970 * 1000))).font(.body(11)).foregroundStyle(Palette.ink3) }
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 6) {
                            ForEach(glyphs, id: \.0) { key, glyph in
                                let n = item.reactions.first(where: { $0.emoji == key })?.count ?? 0
                                Button { Task { vm.model_selected = model.selectedCircleId; await vm.react(model.api, item: item, emoji: key) } } label: {
                                    Text(n > 0 ? "\(glyph) \(n)" : glyph).font(.body(13, weight: .bold))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Capsule().fill(item.myReaction == key ? Palette.primarySoft : Palette.bg))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(12).card(radius: 20)
                }
                if vm.cursor != nil { Button("Load more") { Task { if let id = model.selectedCircleId { await vm.load(model.api, circleId: id, more: true) } } }.buttonStyle(.chunky(.secondary, compact: true)) }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async { if let id = model.selectedCircleId { await vm.load(model.api, circleId: id) } else { vm.loading = false } }
}

// MARK: member moderation

struct MemberActions: View {
    @EnvironmentObject private var model: AppModel
    let member: MemberDto
    let circleId: String
    let myRole: String
    var done: (String) -> Void
    @State private var reporting = false
    @State private var confirmRemove = false

    private var isMe: Bool { member.userId == model.me?.id }
    private var canManage: Bool { !isMe && member.role != "OWNER" && (myRole == "OWNER" || (myRole == "ADMIN" && member.role == "MEMBER")) }

    var body: some View {
        if !isMe || canManage {
            Menu {
                if canManage && myRole == "OWNER" {
                    Button(member.role == "ADMIN" ? "Make member" : "Make admin") { run("Role changed") { try await model.api.setRole(circleId: circleId, userId: member.userId, role: member.role == "ADMIN" ? "MEMBER" : "ADMIN") } }
                }
                if canManage { Button("Remove from circle", role: .destructive) { confirmRemove = true } }
                if !isMe {
                    Button(member.blockedByMe ? "Unblock" : "Block") { run(member.blockedByMe ? "Unblocked" : "Blocked") { member.blockedByMe ? try await model.api.unblock(member.userId) : try await model.api.block(member.userId) } }
                    Button("Report") { reporting = true }
                }
            } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.ink2).frame(width: 34, height: 34) }
            .confirmationDialog("Remove \(member.displayName)?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { run("Removed") { try await model.api.removeMember(circleId: circleId, userId: member.userId) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Why report \(member.displayName)?", isPresented: $reporting, titleVisibility: .visible) {
                ForEach([("UNWANTED_TRACKING", "Tracking me without consent"), ("HARASSMENT", "Harassment"), ("IMPERSONATION", "Pretending to be someone"), ("SPAM", "Spam"), ("OTHER", "Something else")], id: \.0) { r in
                    Button(r.1) { run("Report sent") { try await model.api.report(member.userId, reason: r.0, details: nil, circleId: circleId) } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func run(_ ok: String, _ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); await model.refreshCircles(); await model.loadSelected(); done(ok) }
            catch { done((error as? LocalizedError)?.errorDescription ?? "That didn't work") }
        }
    }
}
